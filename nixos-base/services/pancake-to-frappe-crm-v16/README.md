# Pancake to Frappe CRM v16

`myOpt.pancake-to-frappe-crm-v16.<instance>` performs one-way lead synchronization from a Pancake page to a Frappe CRM v16 site. The Axum webhook endpoint listens on a Unix socket. The module publishes it through `myOpt.proxy-compose`, forces the Caddy backend, disables Cloudflared for this route, and enforces the configured source IP allowlist in both Caddy and the application. Caddy overwrites `X-Forwarded-For` with the direct TCP peer address rather than trusting incoming headers. Expose Caddy directly to Pancake; this configuration does not trust a CDN or another reverse proxy in front of Caddy.

## Configuration

The Frappe URL, webhook allowlist, service settings, and four SOPS credential files are required. Define `webhook-allowed-ips` exactly once; it is read-only after that definition. The Pancake API URL and Frappe CRM DocType are fixed read-only values (`https://pages.fm/api/public_api/v2` and `CRM Lead`). `CRM Lead` is the Frappe CRM app's DocType in the `FCRM` module, not ERPNext's `Lead` DocType. `netns-id`,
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
  webhook-allowed-ips = [ "203.171.22.6" ];
  message-to-matrix-id = "pancake-alerts";
  netns-id = "pancake-crm";
  squid-id = "pancake-crm";
  sleep-on-idle-id = "pancake-crm";
  proxy-compose-id = "pancake-crm";
  squid = {
    http-port = 3130;
    proxy-port = 3131;
  };
  modules.proxy-compose = { hostname = "pancake-sync.example.com"; };
  sops.credentials = {
    pancake-page-id = {
      key = "pancake-page-id";
      sopsFile = ./secrets/pancake-page-id.sops;
    };
    pancake-page-access-token = {
      key = "pancake-page-access-token";
      sopsFile = ./secrets/pancake-page-access-token.sops;
    };
    frappe-api-key = {
      key = "frappe-api-key";
      sopsFile = ./secrets/frappe-api-key.sops;
    };
    frappe-api-secret = {
      key = "frappe-api-secret";
      sopsFile = ./secrets/frappe-api-secret.sops;
    };
  };
};
```

Configure the named `myOpt.message-to-matrix` instance separately. Each entry under `sops.credentials` requires a `key` and a separate `sopsFile`. The `key` is the required sops-nix secret identifier (the attribute name under `sops.secrets`); it is not a field inside the encrypted file, has no default, and must be globally unique across enabled Pancake instances.

Each SOPS file contains exactly one plain-text value: the page ID, page access token, Frappe API key, or Frappe API secret. They are configured with sops-nix `format = "binary"`, so the decrypted file contains the text directly rather than JSON or another structured document. Keep each credential in its own encrypted file and do not commit decrypted credentials.

The webhook and repair units load the four files using systemd `LoadCredential`; credentials are not passed through environment variables. The Rust service reads and validates each credential independently. The `systemd-credential-names` options configure the names visible below `%d`; their defaults are `pancake-page-id`, `pancake-page-access-token`, `frappe-api-key`, `frappe-api-secret`, and `matrix-totp-secret`. Override an individual name with an assignment such as `systemd-credential-names.pancake-page-id = "page-id"`. Reqwest URL path segments encode the Pancake page ID, Frappe doctype, and record name separately. Replace the example webhook allowlist with verified Pancake source addresses. Register `https://pancake-sync.example.com/webhook` with Pancake. The configured external-ID field stores Pancake's `customer_id`, not a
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
- `readiness.nix` defines a `Type=oneshot`, `RemainAfterExit=true` check against the socket.
- `repair.nix` runs cursor-based Pancake conversation repair; `repair-timer.nix` schedules it.
- `egress.nix` assigns both units to the Squid-backed network namespace.
- `package.nix` builds with Fenix nightly's Cranelift codegen backend and enables Cargo tests.
- `tests/mock_backends.rs` exercises webhook allowlisting, mock Frappe/Pancake requests, repair cursor persistence, and Matrix error alerts.

Axum 0.8.9 remains the latest stable Axum release. Reqwest 0.13.5, HMAC 0.13.0, SHA-1 0.11.0, and Tokio 1.54.1 require Rust 1.85 or newer, which the pinned Fenix nightly satisfies. RFC 4648 base32 decoding uses `data-encoding` 2.11.1. Reqwest uses Rustls' platform verifier and system-proxy support, relying on the host's system CA trust store. Run the mock tests with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`.

Webhook events are persisted as JSON files under the service state directory before the endpoint returns HTTP 200. The queue is limited to 1,024 events and 64 MiB; a full or unavailable queue returns HTTP 503 so Pancake can retry delivery. Transient synchronization failures remain queued and are retried with capped exponential backoff and jitter for up to 12 queue attempts. Permanent failures and exhausted retries are moved to `.failed` files for manual inspection; these files count toward the queue limits. Events are processed in arrival order per Pancake customer so a delayed older event cannot overwrite a newer contact update. Successful events are removed only after the Frappe operation succeeds. The queue survives service restarts, while the periodic conversation-list repair remains the reconciliation path for webhook events without a customer ID.

Pancake and Frappe GET/PUT requests retry transient transport errors, HTTP 408, HTTP 429, and HTTP 5xx responses up to four attempts. Numeric Retry-After values are honored up to five minutes. POST requests are not automatically retried because a timeout can occur after a record was created; the integration instead looks up the unique Pancake customer ID before deciding whether to update or return the creation error. Review the field mapping and Pancake pagination against your live accounts before deployment.

The webhook and repair units share the named systemd DynamicUser identity and persistent state directory. The readiness unit uses the same identity to access the webhook socket. All three use that identity’s dynamic primary group. The Message-to-Matrix sleep-on-idle proxy socket is mode `0666`; every local user can connect, while the application requires a valid TOTP code for each message request. Its origin socket remains private inside the service runtime directory. The public-facing Pancake proxy socket remains `root:caddy` with mode `0660` for Caddy access.
