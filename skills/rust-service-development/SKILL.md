---
name: rust-service-development
description: Use when changing or testing the Rust services in message-to-matrix or pancake-to-frappe-crm-v16.
---

# Rust service development

## Workflow

1. Read the service's canonical documentation before changing Rust code, Nix packaging, credentials, or runtime behavior.
2. Prefer maintained crates for protocol, cryptography, HTTP, and serialization work; avoid replacing mature crates with bespoke implementations.
3. Keep credentials in the existing SOPS and systemd `LoadCredential` flow. Do not log secret values.
4. Keep outbound HTTP traffic within the configured Squid-backed namespace; do not add direct public egress as a shortcut.
5. Preserve separate service entry points when the Nix units intentionally build and test independent binaries.
6. Add tests for both success and failure behavior, including redaction and alert paths where relevant.
7. Run focused Cargo tests and corresponding Nix package/build checks available in the environment.
8. Update the canonical service reference when public behavior, options, or operational assumptions change.

## Commands

Run the complete Pancake service suite from the repository root:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml
```

To run only repair tests, add `--test repair`. The webhook and repair cases are separate test targets.

## Canonical references

- [Message-to-Matrix architecture, credentials, and build](../../docs/services/message-to-matrix.md)
- [Pancake-to-Frappe CRM configuration, behavior, and tests](../../docs/services/pancake-to-frappe-crm-v16.md)
- [Frappe v16 composition](../../docs/services/frappe-v16.md)
- [Frappe CRM note-field integration](../../docs/services/frappe-crm-note-field.md)
