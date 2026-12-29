# Pancake to Frappe CRM v16

`myOpt.pancake-to-frappe-crm-v16.<instance>` performs one-way lead synchronization from a Pancake page to a Frappe CRM v16 site. The Axum webhook endpoint listens on a Unix socket and is published directly through a configured Cloudflare Tunnel to the sleep-on-idle socket. Caddy is disabled for this route. The Rust service enforces the configured source-IP allowlist using Cloudflare’s `CF-Connecting-IP` header; only the Cloudflare Tunnel should expose the endpoint.

## Configuration

The Frappe URL, service settings, one shared SOPS credential file, and Cloudflare Tunnel ID and credentials are required. `webhook.enable` and `repair.enable` independently control the public webhook and scheduled repair; set both flags explicitly. Scheduled repairs require `repair.OnBootSec`, `repair.OnUnitActiveSec`, and `repair.RandomizedDelaySec`, with no defaults. `webhook-allowed-ips` is read-only and defaults to `203.171.22.6`, the fixed webhook source IP documented in Pancake's webhook API specification (`https://developer.pancake.biz/openapi/webhook.yaml`); the option description cites that URL. The Pancake API URL and Frappe CRM DocType are fixed read-only values (`https://pages.fm/api/public_api/v2` and `CRM Lead`). `CRM Lead` is the Frappe CRM app's DocType in the `FCRM` module, not ERPNext's `Lead` DocType. `netns-id`,
`squid-id`, `sleep-on-idle-id`, and `proxy-compose-id` default to the
instance name and can be overridden independently. `serviceUnit` and `repairServiceUnit` are generated unit names. The sleep-on-idle proxy checks Rust readiness at `/healthz/readiness`; no separate systemd readiness service is installed.

Replace `stateDir` with `webhook.StateDirectory` and `repair.StateDirectory` for the enabled units. Each enabled unit requires a path relative to `/var/lib`. To preserve existing state without moving files, set both options to the old directory name without the `/var/lib/` prefix. If you split the directories, stop both units and move `queue/` to the webhook directory and `cursor` to the repair directory before restarting.

Set the host listener with `modules.squid.port` and the namespace listener with `squid.proxy-port`. Supply the Squid package through `modules.squid.package` or directly on the host’s `myOpt.squid` instance. The client key is the service instance name, not `squid-id`. Use a distinct `squid-id` so Squid’s default sleep-on-idle endpoint does not overlap the service endpoint. For example:

```nix
myOpt.pancake-to-frappe-crm-v16.crm = {
  enable = true;
  webhook.enable = true;
  webhook.StateDirectory = "pancake-to-frappe-crm-v16/crm/webhook";
  frappe-url = "https://crm.example.com";
  external-id-field = "custom_pancake_customer_id";
  date-received-field = "custom_pancake_date_received";
  lead-source = "Pancake";
  duplicate-older-than = null;
  repair = {
    enable = true;
    StateDirectory = "pancake-to-frappe-crm-v16/crm/repair";
    OnBootSec = "60min";
    OnUnitActiveSec = "60min";
    RandomizedDelaySec = "59sec";
  };
  message-to-matrix-id = "pancake-alerts";
  netns-id = "pancake-crm";
  squid-id = "squid-crm";
  sleep-on-idle-id = "pancake-crm";
  proxy-compose-id = "pancake-crm";
  squid.proxy-port = 3131;
  modules.squid.port = 3130;
  modules.proxy-compose = {
    hostname = "pancake-sync.example.com";
    modules.cloudflared = {
      tunnel-id = "<existing-tunnel-uuid>";
      sops.credential.sopsFile = ./secrets/cloudflared.yaml;
    };
  };
  sops = let
    sopsFile = ./secrets/pancake-to-frappe-crm-v16.yaml;
  in {
    pancake-page-id = {
      inherit sopsFile;
      key = "pancake-page-id";
    };
    pancake-page-access-token = {
      inherit sopsFile;
      key = "pancake-page-access-token";
    };
    frappe-api-key = {
      inherit sopsFile;
      key = "frappe-api-key";
    };
    frappe-api-secret = {
      inherit sopsFile;
      key = "frappe-api-secret";
    };
  };
};
```

Configure the hostname in the existing Cloudflare Tunnel so it points to this instance. The module adds the hostname ingress to the tunnel and targets the sleep-on-idle Unix socket directly; it does not configure DNS or use Caddy or Terraform.

Configure the named `myOpt.message-to-matrix` instance separately. Each `sops.<credential>.sopsFile` points to an encrypted YAML file. The example shares one file across all four credentials. Each credential's required `key` is both its sops-nix secret identifier and the YAML key path to extract; it has no default and must be globally unique across enabled Pancake instances. The YAML file holds four scalar string values, not a JSON object. sops-nix extracts each scalar into its own decrypted file, which is then loaded as a separate plain-text systemd credential. No `binary` format override is used. Keep the encrypted file private and do not commit decrypted credentials.

The webhook and repair units load the four API files using systemd `LoadCredential`; credentials are not passed through environment variables. The Rust service reads and validates each credential independently. The `systemd-credential-names` options configure the names visible below `%d`; their defaults are `pancake-page-id`, `pancake-page-access-token`, `frappe-api-key`, `frappe-api-secret`, and `matrix-totp-secret`. Override an individual name with an assignment such as `systemd-credential-names.pancake-page-id = "page-id"`. Reqwest URL path segments encode the Pancake page ID, Frappe doctype, and record name separately. The webhook allowlist uses the read-only default described above. Register `https://pancake-sync.example.com/webhook` with Pancake. The configured external-ID field stores Pancake's `customer_id`, not a
conversation ID or a phone number. Conversations from the same customer
therefore update the same Frappe Lead, including changes to the customer's
name, email, and phone number, unless `duplicate-older-than` applies as
described below. Create the field on the Frappe doctype and enable its
**Unique** property; a deployment that enables `duplicate-older-than` must
drop that property again, because a duplicate writes the same customer ID
onto a second Lead and a uniqueness conflict otherwise moves the event to a
`.failed` file with a Matrix alert. The service requests up to two matches
and stops with an error if multiple matches survive the cutoff filter. If
webhook and repair requests race to create the same record, a uniqueness
conflict triggers up to four follow-up lookups to find and update the record
that won the insert, allowing briefly delayed visibility to settle. Configure `lead-source` with the exact CRM Lead Source record name
that the service writes to the CRM Lead `source` Link field. A Frappe
administrator must create that record in the CRM Lead Source DocType. Sales
Hierarchy can restrict Lead visibility, so the integration account must be
assigned the Sales Manager role and remain outside the Sales Hierarchy tree to
access all Leads. The integration account does not create reference records.
The `external-id-field`
and `date-received-field` options must name existing fields on CRM Lead. The former stores Pancake's
`customer_id`; the latter must be a Date field. The service does not perform
a metadata or Lead Source preflight because its restricted API account cannot
read DocType metadata or CRM Lead Source records. When Frappe rejects a
configured source or field, the error identifies the configuration that
needs administrator attention. The mapping writes `first_name`, `email`,
`mobile_no`, `source`, the customer ID, and the date received; updates omit
`status` so the existing CRM Lead status is preserved. The webhook test checks
that an existing `Qualified` status is not sent in the update payload. Both webhook
and repair synchronization skip contacts without a nonblank phone number before
querying or writing Frappe. Phone numbers are read from the supported contact
fields or the first nonblank entry in `recent_phone_numbers`; skipped contacts
can synchronize when a later webhook or repair response includes their number.

The `date-received-field` option is explicitly configured with no default and
names a Date field on the Frappe doctype that stores when the lead was
received. The service writes the UTC+0 date as `YYYY-MM-DD`, the calendar
date of the received timestamp in UTC+0 without timezone conversion. The
synchronization takes the conversation's `inserted_at` (its creation time)
when present and otherwise the triggering webhook message's `inserted_at`. The
value is written when the Lead is created, and later updates replace it only
with an earlier date, so the scheduled repair can backfill and correct the
field without later messages drifting it forward.

The `duplicate-older-than` option defaults to `null`, which disables age filtering.
Omit the option or set `duplicate-older-than = null;` to update an existing
customer's Lead regardless of its date received, including historical Leads
created earlier in the same import or a previous repair run. Keep the external-ID
field unique in this mode. Existing configurations that explicitly set a duration
must remove that assignment or change it to `null` to disable the filter. The
service omits `--duplicate-older-than` when the Nix option is `null`; direct CLI
invocations also disable filtering by omitting the flag, not by passing the
literal string `null`.

To opt into age-based duplication, set a duration such as `"30d"`: one number
followed by `s`, `min`, `h`, `d`, or `w`. With a duration configured,
each lookup computes the cutoff as the current UTC+0 time minus that
duration, so the window moves with the clock instead of needing a manual
date bump. Coreutils `date` performs the calendar arithmetic, and both units
add `${pkgs.coreutils}/bin` to their `Path` because `ProtectSystem = "strict"`
hides the standard tool directories. Every Frappe lookup discards Lead
matches whose date received is older than the cutoff: when only discarded
matches remain, synchronization creates a duplicate Lead instead of
updating one, and a match dated on or after the cutoff (or without a date
received) receives the update as before. The create-race fallback resolves
matches with the same rule, so an older winning record is never updated in
place. Because a duplicate carries the earlier received date of its
conversation, a conversation that started before the cutoff creates one
duplicate per synchronization event.

Webhook payloads without a customer ID are not used to create a Lead; the
periodic conversation repair obtains the full conversation record, including
its customer ID, and synchronizes it. Existing Leads created by earlier
conversation-ID-based versions are not automatically merged. Before switching
an existing deployment, create and configure a unique customer-ID field and
reconcile its existing conversation-based Leads.

## Egress and alerts

The Rust service and repair unit run in a network namespace without direct public egress. Reqwest uses the proxy environment supplied by the Squid module; Squid allows HTTPS CONNECT only to the Pancake and Frappe DNS hostnames derived from the required HTTPS URLs. Both units wait for Squid’s `readyUnit` before starting. The configured Message-to-Matrix service receives alerts over its Unix socket when webhook processing or a scheduled repair fails. Alerts identify the instance and operation, include the affected Pancake conversation and customer IDs when available, and show webhook retry state or the scheduled-repair page and time window. HTTP failures include the request method, endpoint without query parameters, status, and a bounded response-body excerpt; error bodies are read up to 16 KiB and diagnostic text is capped at 1,200 characters plus a truncation marker. Successful HTTP responses containing invalid JSON also include a redacted, bounded excerpt. Frappe authorization values and sensitive query values are redacted. When Pancake returns `success: false`, the repair error and alert include its available `message`, `error`, `error_code`, `message_code`, and `permission` fields; responses without those fields produce a clear fallback error.

## Units and tests

- `src/lib.rs` holds the shared Axum Unix-socket webhook, durable queue, retrying HTTP client, lead synchronization, cutoff logic, and cursor repair; `src/bin/webhook.rs` and `src/bin/repair.rs` are separate binaries, so a repair-only deployment never builds or tests the webhook entry point.
- `webhook.nix` runs the `webhook` binary and queues accepted events for synchronization.
- `repair.nix` runs the `repair` binary for cursor-based Pancake conversation repair; `repair-timer.nix` schedules it.
- `egress.nix` assigns both units to the Squid-backed network namespace.
- `package.nix` uses a fileset containing `Cargo.toml`, `Cargo.lock`, and Rust implementation and test files under `src/` and `tests/`; service Nix modules and documentation therefore do not affect the Rust source hash. It builds one binary per invocation through the `bin` argument, so each unit builds and tests only its own entry point and test target. Shared Rust code changes still affect both binaries. It builds with Fenix nightly's Cranelift codegen backend, exports `SSL_CERT_FILE` from `cacert` and `${coreutils}/bin` on `PATH` for the tests, and enables Cargo tests. The package sets `dontCargoUseSystemLibs = true` because Nixpkgs 26.11 otherwise forces `aws-lc-sys` to link against its system AWS-LC package; the crate therefore compiles its bundled AWS-LC.
- `tests/webhook.rs` exercises allowlisting from `CF-Connecting-IP`, rejection of a forged `X-Forwarded-For`, mock Frappe requests, phone-only synchronization, duration-gated duplicate creation, duplicate external IDs, and Matrix error alerts; `tests/repair.rs` covers cursor persistence, lead creation and updates, phone-number reconciliation, the explicit-duration uniqueness conflict, and reuse of historical customer Leads across conversations and repeated imports with age filtering disabled. Both use the helpers in `tests/common/mod.rs`.

Axum 0.8.9 remains the latest stable Axum release. Reqwest 0.13.5, HMAC 0.13.0, SHA-1 0.11.0, and Tokio 1.54.1 require Rust 1.85 or newer, which the pinned Fenix nightly satisfies. RFC 4648 base32 decoding uses `data-encoding` 2.11.1. Reqwest uses Rustls' platform verifier and system-proxy support, relying on the host's system CA trust store; the build sandbox has none, so `package.nix` points `SSL_CERT_FILE` at `cacert`. Run the mock tests with `cargo test --features webhook,repair --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`.

Webhook events are persisted as JSON files under the service state directory before the endpoint returns HTTP 200. The queue is limited to 1,024 events and 64 MiB; a full or unavailable queue returns HTTP 503 so Pancake can retry delivery. Transient synchronization failures remain queued and are retried with capped exponential backoff and jitter for up to 12 queue attempts. Permanent failures and exhausted retries are moved to `.failed` files for manual inspection; these files count toward the queue limits. Events are processed in arrival order per Pancake customer so a delayed older event cannot overwrite a newer contact update. Successful events are removed only after the Frappe operation succeeds. The queue survives service restarts, while the periodic conversation-list repair remains the reconciliation path for webhook events without a customer ID.

Pancake and Frappe GET/PUT requests retry transient transport errors, HTTP 408, HTTP 429, and HTTP 5xx responses up to four attempts. Numeric Retry-After values are honored up to five minutes. POST requests are not automatically retried because a timeout can occur after a record was created; the integration instead looks up the unique Pancake customer ID before deciding whether to update or return the creation error. Review the field mapping and Pancake pagination against your live accounts before deployment.

The webhook and repair units share the named systemd DynamicUser identity but configure their persistent state directories independently. The Message-to-Matrix sleep-on-idle proxy socket is mode `0666`; every local user can connect, while the application requires a valid TOTP code for each message request. Its origin socket remains private inside the service runtime directory. The webhook unit's runtime directory is the parent folder of the webhook socket, created when the unit starts and removed when it stops. The Cloudflare Tunnel connects to the root-only sleep-on-idle proxy socket; there is no Caddy socket for this route.


## Implementation and tests

`src/lib.rs` contains the shared Axum Unix-socket webhook and readiness endpoints, durable file-backed webhook queue, retrying Pancake/Frappe HTTP client, lead synchronization, cutoff logic, cursor repair, IP/CIDR checks, and Matrix notifications. The webhook and repair binaries are separate entry points over this library. A repair-only deployment therefore builds and tests only the repair entry point; shared library changes still affect both.

Repair requests use the saved cursor as `since` with a 60-second overlap and capture one `until` timestamp at startup, reusing that upper bound across every page in the run. The webhook binary serves the socket and drains the queue; the repair binary runs one cursor-based pass and reports failures to Message-to-Matrix.

The mock test targets launch the webhook or repair binary against local Pancake and Frappe HTTP servers and a Unix-socket Matrix endpoint. Webhook tests cover source-IP enforcement, lead mapping, date handling, duplicate protection, retries, durable failure retention, and diagnostic Matrix alerts. Repair tests cover cursor persistence, lead creation and updates, phone-number reconciliation, API error diagnostics, and failure preservation. Shared unit tests cover credential redaction, bounded HTTP error-body reads, malformed-JSON excerpts, and retry classification.

Run the complete service test suite from the repository root:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml
```

To run only repair tests, add `--test repair`; webhook tests are a separate target. The Nix package also builds one binary per invocation through its `bin` argument, so each unit builds and tests only its own entry point and test target.



## General guidance

See [Rust service development](rust-service-development.md), [Service module development](service-module-development.md), and [Validation](validation.md) for the general implementation workflow and checks.
