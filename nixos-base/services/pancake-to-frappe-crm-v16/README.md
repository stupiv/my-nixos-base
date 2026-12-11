# Pancake to Frappe CRM v16

`myOpt.pancake-to-frappe-crm-v16.<instance>` performs one-way lead synchronization from a Pancake page to a Frappe CRM v16 site. The Axum webhook endpoint listens on a Unix socket and is published through a Cloudflare Tunnel and a local Caddy Unix-socket proxy. Caddy only forwards requests; Cloudflare's WAF rule and the application enforce the source IP allowlist. The application checks `CF-Connecting-IP`, not `X-Forwarded-For`, and the tunnel must be the only public ingress path.

## Configuration

The Frappe URL, service settings, one shared SOPS credential file, and Cloudflare Tunnel credentials are required. `webhook-allowed-ips` is read-only and defaults to `203.171.22.6`, the fixed webhook source IP documented in Pancake's webhook API specification (`https://developer.pancake.biz/openapi/webhook.yaml`); the option description cites that URL. Keep the allowlist in `cloudflare.tf` synchronized with this value. The Pancake API URL and Frappe CRM DocType are fixed read-only values (`https://pages.fm/api/public_api/v2` and `CRM Lead`). `CRM Lead` is the Frappe CRM app's DocType in the `FCRM` module, not ERPNext's `Lead` DocType. `netns-id`,
`squid-id`, `sleep-on-idle-id`, and `proxy-compose-id` default to the
instance name and can be overridden independently. `readyServiceName`
defaults to `${cfg.serviceName}-ready`; `serviceUnit` and
`repairServiceUnit` are read-only generated unit names. For example:

```nix
myOpt.pancake-to-frappe-crm-v16.crm = {
  enable = true;
  frappe-url = "https://crm.example.com";
  external-id-field = "custom_pancake_customer_id";
  repair-interval = "*:0/5";
  message-to-matrix-id = "pancake-alerts";
  netns-id = "pancake-crm";
  squid-id = "pancake-crm";
  sleep-on-idle-id = "pancake-crm";
  proxy-compose-id = "pancake-crm";
  squid = {
    http-port = 3130;
    proxy-port = 3131;
  };
  modules.proxy-compose = {
    hostname = "pancake-sync.example.com";
    modules.cloudflared = {
      tunnel-id = "<existing-tunnel-uuid>";
      sops.credential.sopsFile = ./secrets/cloudflared.yaml;
    };
  };
  sops.credentials = {
    sopsFile = ./secrets/pancake-to-frappe-crm-v16.yaml;
    pancake-page-id.key = "pancake-page-id";
    pancake-page-access-token.key = "pancake-page-access-token";
    frappe-api-key.key = "frappe-api-key";
    frappe-api-secret.key = "frappe-api-secret";
  };
};
```

`cloudflare.tf` configures a proxied CNAME for the existing locally managed tunnel and blocks non-allowlisted requests to this hostname in the zone's custom WAF phase. Set `zone_id`, `hostname`, and `tunnel_id` in `terraform.tfvars`, keep `webhook_allowed_ips` aligned with the NixOS allowlist, and provide a Cloudflare API token with DNS and WAF edit permissions through `CLOUDFLARE_API_TOKEN`. Run `tofu init`, `tofu plan`, and `tofu apply` from this directory. If the zone already has a custom WAF ruleset in this phase, add the rule to that managed ruleset rather than creating a competing ruleset.

Configure the named `myOpt.message-to-matrix` instance separately. `sops.credentials.sopsFile` is the one shared SOPS YAML file. Each credential's required `key` is both its sops-nix secret identifier and the YAML key path to extract; it has no default and must be globally unique across enabled Pancake instances. The YAML file holds four scalar string values, not a JSON object. sops-nix extracts each scalar into its own decrypted file, which is then loaded as a separate plain-text systemd credential. No `binary` format override is used. Keep the encrypted file private and do not commit decrypted credentials.

The webhook and repair units load the four files using systemd `LoadCredential`; credentials are not passed through environment variables. The Rust service reads and validates each credential independently. The `systemd-credential-names` options configure the names visible below `%d`; their defaults are `pancake-page-id`, `pancake-page-access-token`, `frappe-api-key`, `frappe-api-secret`, and `matrix-totp-secret`. Override an individual name with an assignment such as `systemd-credential-names.pancake-page-id = "page-id"`. Reqwest URL path segments encode the Pancake page ID, Frappe doctype, and record name separately. The webhook allowlist uses the read-only default described above. Register `https://pancake-sync.example.com/webhook` with Pancake. The configured external-ID field stores Pancake's `customer_id`, not a
conversation ID or a phone number. Conversations from the same customer
therefore update the same Frappe Lead, including changes to the customer's
name, email, and phone number. Create the field on the Frappe doctype and enable
its **Unique** property. The service requests up to two matches and stops with
an error if existing duplicate customer IDs are found. If webhook and repair
requests race to create the same record, a uniqueness conflict triggers a
second lookup and updates the record that won the insert. Create the
`Pancake` CRM Lead Source before syncing. The mapping writes `first_name`,
`email`, `mobile_no`, `source`, and the customer ID; customize it if your
site requires other fields.

Webhook payloads without a customer ID are not used to create a Lead; the
periodic conversation repair obtains the full conversation record, including
its customer ID, and synchronizes it. Existing Leads created by earlier
conversation-ID-based versions are not automatically merged. Before switching
an existing deployment, create and configure a unique customer-ID field and
reconcile its existing conversation-based Leads.

## Egress and alerts

The Rust service and repair unit run in a network namespace without direct public egress. Reqwest uses the proxy environment supplied by the Squid module; Squid allows HTTPS CONNECT only to the Pancake and Frappe DNS hostnames derived from the required HTTPS URLs. The unit depends on Squid's egress health check. The configured Message-to-Matrix service receives alerts over its Unix socket when webhook processing or a scheduled repair fails. The notifier authenticates to that socket with a TOTP code generated from the referenced SOPS secret.

## Units and tests

- `webhook.nix` runs the Axum Unix-socket service and queues accepted events for synchronization.
- `readiness.nix` defines a `Type=oneshot`, `RemainAfterExit=true` systemd check that waits for `network-online.target` and retries the public `https://${hostname}/healthz/readiness` endpoint until it responds; sleep-on-idle also checks readiness before proxying.
- `cloudflare.tf` configures the proxied tunnel DNS record and Cloudflare WAF IP allowlist.
- `repair.nix` runs cursor-based Pancake conversation repair; `repair-timer.nix` schedules it.
- `egress.nix` assigns both units to the Squid-backed network namespace.
- `package.nix` builds with Fenix nightly's Cranelift codegen backend and enables Cargo tests.
- `tests/mock_backends.rs` exercises webhook allowlisting, mock Frappe/Pancake requests, repair cursor persistence, and Matrix error alerts.

Axum 0.8.9 remains the latest stable Axum release. Reqwest 0.13.5, HMAC 0.13.0, SHA-1 0.11.0, and Tokio 1.54.1 require Rust 1.85 or newer, which the pinned Fenix nightly satisfies. RFC 4648 base32 decoding uses `data-encoding` 2.11.1. Reqwest uses Rustls' platform verifier and system-proxy support, relying on the host's system CA trust store. Run the mock tests with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`.

Webhook events are persisted as JSON files under the service state directory before the endpoint returns HTTP 200. The queue is limited to 1,024 events and 64 MiB; a full or unavailable queue returns HTTP 503 so Pancake can retry delivery. Transient synchronization failures remain queued and are retried with capped exponential backoff and jitter for up to 12 queue attempts. Permanent failures and exhausted retries are moved to `.failed` files for manual inspection; these files count toward the queue limits. Events are processed in arrival order per Pancake customer so a delayed older event cannot overwrite a newer contact update. Successful events are removed only after the Frappe operation succeeds. The queue survives service restarts, while the periodic conversation-list repair remains the reconciliation path for webhook events without a customer ID.

Pancake and Frappe GET/PUT requests retry transient transport errors, HTTP 408, HTTP 429, and HTTP 5xx responses up to four attempts. Numeric Retry-After values are honored up to five minutes. POST requests are not automatically retried because a timeout can occur after a record was created; the integration instead looks up the unique Pancake customer ID before deciding whether to update or return the creation error. Review the field mapping and Pancake pagination against your live accounts before deployment.

The webhook and repair units share the named systemd DynamicUser identity and persistent state directory. The readiness unit uses the same identity and checks the webhook through its public HTTPS URL, not the local Unix socket. All three use that identity’s dynamic primary group. The Message-to-Matrix sleep-on-idle proxy socket is mode `0666`; every local user can connect, while the application requires a valid TOTP code for each message request. Its origin socket remains private inside the service runtime directory. The Pancake proxy socket is `root:caddy` with mode `0660` for Caddy access; Caddy does not apply the source-IP policy.
