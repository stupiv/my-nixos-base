---
name: rust-service-development
description: Use when changing or testing the Rust services in message-to-matrix or pancake-to-frappe-crm-v16.
---

# Rust service development

## Workflow

1. Read the service's canonical service reference before changing Rust code, Nix packaging, credentials, or runtime behavior.
2. Prefer maintained crates for protocol, cryptography, HTTP, and serialization work; avoid replacing mature crates with bespoke implementations.
3. Keep credentials in the existing SOPS and systemd `LoadCredential` flow. Do not log secret values.
4. Keep outbound HTTP traffic within the configured Squid-backed namespace; do not add direct public egress as a shortcut.
5. Preserve separate service entry points when the Nix units intentionally build and test independent binaries.
6. Add tests for both success and failure behavior, including redaction and alert paths where relevant.
7. Run focused Cargo tests and corresponding Nix package/build checks available in the environment.
8. Update the canonical service reference when public behavior, options, or implementation assumptions change.

## Commands

Run all Pancake integration tests from the repository root. Both feature flags are needed because each test target declares its own required feature:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features webhook,repair
```

Run an individual integration target by selecting its corresponding feature:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features repair --test repair
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features webhook --test webhook
```

The Message-to-Matrix crate currently has no dedicated Rust test targets; this command still checks that the crate compiles:

```sh
cargo test --manifest-path nixos-base/services/message-to-matrix/Cargo.toml
```

Run Rust formatting checks for either manifest with:

```sh
cargo fmt --manifest-path <path-to-Cargo.toml> -- --check
```

## Implementation map

- Message-to-Matrix: `nixos-base/services/message-to-matrix/Cargo.toml`, `src/main.rs`, and `package.nix`.
- Pancake-to-Frappe CRM: `nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`, `src/`, `tests/`, and `package.nix`.
- Nix service integration and systemd contracts are defined alongside each Rust package in its service directory.

## General guidance

- [Service module development](service-module-development.md)
- [Nix module development](nix-module-development.md)
- [Validation](validation.md)
