# Pancake to Frappe CRM v16

`myOpt.pancake-to-frappe-crm-v16.<instance>` performs one-way lead synchronization from a Pancake page to a Frappe CRM v16 site. The webhook endpoint listens on a Unix socket. The module publishes it through `myOpt.proxy-compose`, forces the Caddy backend, disables Cloudflared for this route, and uses the configured source IP allowlist in both Caddy and the application. Caddy overwrites `X-Forwarded-For` with the direct TCP peer address, rather than trusting incoming headers. Expose Caddy directly to Pancake; this configuration does not trust a CDN or another reverse proxy in front of Caddy. Both Unix sockets restrict access to the service, root, and the trusted Caddy group.

## Configuration

All instance options are required. For example:

```nix
myOpt.pancake-to-frappe-crm-v16.crm = {
  enable = true;
  pancake-url = "https://pages.fm/api/public_api/v2";
  frappe-url = "https://crm.example.com";
  doctype = "CRM Lead";
  external-id-field = "custom_pancake_conversation_id";
  repair-interval = "*:0/5";
  webhook-allowed-ips = [ "203.171.22.6" ];
  modules.proxy-compose.hostname = "pancake-sync.example.com";
  sops.credentials.sopsFile = ./secrets/pancake-to-frappe-crm-v16.json;
};
```

The encrypted SOPS JSON file must contain these fields:

```json
{
  "pancake_page_id": "<page ID>",
  "pancake_page_access_token": "<page access token>",
  "frappe_api_key": "<API key>",
  "frappe_api_secret": "<API secret>"
}
```

Do not commit decrypted credentials. The units load the SOPS file through systemd credentials; API secrets are not passed in environment variables. Configure the Caddy hostname and DNS/firewall to point at the host. Replace the example allowlist with verified Pancake webhook source addresses; the example is not an authoritative source list. Register `https://pancake-sync.example.com/webhook` with Pancake. The Frappe doctype must have the configured external-ID field, and it must be unique to prevent duplicate leads during concurrent webhook and repair requests. Create the `Pancake` CRM Lead Source before syncing. The mapping writes `first_name`, `email`, `mobile_no`, `source`, and the external ID; customize it if your site requires other fields.

## Units and tests

- `webhook.nix` runs the Rust Unix-socket webhook and queues accepted events for synchronization.
- `readiness.nix` defines a `Type=oneshot`, `RemainAfterExit=true` readiness check against the socket.
- `repair.nix` runs cursor-based Pancake conversation repair; `repair-timer.nix` schedules it.
- `package.nix` builds the Rust package with the nightly `rustc_codegen_cranelift` backend and enables Cargo tests.
- `tests/mock_backends.rs` exercises webhook and repair behavior against local mock Pancake and Frappe HTTP backends.

The Frappe API key and secret use the standard `Authorization: token key:secret` header. The Pancake page token is sent as the documented `page_access_token` query parameter through a private temporary curl config file.

## Validation status

Run the mock tests with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`; `curl` and `jq` must be on PATH. The Nix package enables these tests during its check phase and selects Fenix's complete nightly toolchain with `rustc-codegen-cranelift-preview` and `-Zcodegen-backend=cranelift`. Pass the `fenix` input through the consuming host's `specialArgs.inputs`.

This sandbox has neither Cargo nor Nix, so compilation, mock tests, Nix evaluation, and a host build remain unverified. JSON-lockfile and whitespace checks passed. Validate the package and consuming host before deployment.

Webhook acceptance queues work in memory, not durable storage. Failed or interrupted webhook writes rely on the periodic conversation-list repair. Review the field mapping and Pancake pagination against your live accounts before deployment.
