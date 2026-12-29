# Validation

Run checks appropriate to the files and contracts changed. A check that passes only establishes what that check actually exercises; it does not prove runtime behavior or data integrity.

## NixOS modules and profiles

This repository exports NixOS modules but does not define host-specific `nixosConfigurations`. Evaluate or build a representative consuming-host configuration with its real hardware, required host options, package values, and secret declarations. Use the consuming host's established evaluation command; there is no repository-wide host-evaluation command.

`nix flake show` can confirm that flake outputs are discoverable, but it does not evaluate a complete host or validate every module option. Do not report it as a substitute for a consuming-host evaluation.

For service changes, also inspect the active import graph and verify that the relevant option declarations, assertions, readiness dependencies, and runtime units are included in the consuming evaluation.

## Rust services

Run the Pancake integration suite with both service features enabled:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features webhook,repair
```

Run one Pancake integration target when the change is isolated:

```sh
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features repair --test repair
cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml --features webhook --test webhook
```

For Message-to-Matrix, Cargo currently has no dedicated Rust test targets; this command checks that the crate compiles:

```sh
cargo test --manifest-path nixos-base/services/message-to-matrix/Cargo.toml
```

Check Rust formatting with the relevant manifest:

```sh
cargo fmt --manifest-path <path-to-Cargo.toml> -- --check
```

Package builds should also be checked through the repository's Nix packaging when the required build inputs and toolchain are available.

## Agent documentation

From the repository root, check local Markdown links in the root `AGENTS.md` and `agents/`:

```sh
python3 scripts/check-agent-doc-links.py
```

Run this after adding, moving, or renaming a reference. Also review link labels and surrounding text manually: a path existing does not establish that the reference is relevant or up to date.
