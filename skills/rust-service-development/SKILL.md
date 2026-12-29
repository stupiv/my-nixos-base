---
name: rust-service-development
description: Use when changing or testing the Rust services in message-to-matrix or pancake-to-frappe-crm-v16.
---

# Rust service development

## General approach

- Read the service's human-facing guide before changing its Rust code or Nix packaging.
- Prefer well-maintained crates for protocol, cryptography, HTTP, and serialization work. Avoid replacing mature crates with bespoke implementations.
- Keep credentials out of environment variables and logs. Follow the existing systemd `LoadCredential` and SOPS integration.
- Keep HTTP egress behind the service's configured Squid namespace; do not add direct public egress as a shortcut.
- Add no code comments unless explicitly requested.
- Run focused Cargo tests and the corresponding Nix package/build checks available in the environment.

## Message-to-Matrix

- The service accepts `POST /send` over a Unix socket and exposes `GET /healthz`.
- Each send request requires a valid RFC 6238 code in `X-Totp-Code`; use the existing TOTP implementation and tests rather than creating a second authentication path.
- Read Matrix credentials from systemd credential files. Authenticate to the homeserver for each send because sleep-on-idle may freeze the process between requests.
- Keep Reqwest traffic on the Squid-provided proxy environment.
- The implementation and deployment details are in [docs/nixos-base/services/message-to-matrix/](../../docs/nixos-base/services/message-to-matrix/README.md).

## Pancake-to-Frappe CRM

- Keep webhook and repair entry points as separate binaries over the shared library. A repair-only deployment must not build or test the webhook entry point.
- Preserve the durable file-backed webhook queue, bounded retries, duplicate protection, and cursor checkpoint behavior when changing synchronization.
- Keep Frappe API credentials in systemd credential files and alert through the configured Message-to-Matrix Unix socket.
- Exercise HTTP behavior with the local mock Pancake, Frappe, and Matrix servers. Cover both successful synchronization and failure/alert paths.
- Run the service tests from the repository root:

  ```sh
  cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml
  ```

- To run only repair tests, use `--test repair`; the test target is separate from the webhook tests.
- Service architecture, option contracts, and operational caveats are documented in [docs/nixos-base/services/pancake-to-frappe-crm-v16/](../../docs/nixos-base/services/pancake-to-frappe-crm-v16/README.md).
