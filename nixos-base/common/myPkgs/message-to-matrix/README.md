# message-to-matrix package

This directory contains the Rust daemon packaged as `myPkgs.message-to-matrix`:

- `src/main.rs` implements a dependency-free Unix-socket HTTP daemon that verifies a TOTP code (RFC 6238, computed with a hand-rolled SHA-1/HMAC implementation) before shelling out to `curl` to log into a Matrix homeserver and send a message to a fixed room. It re-authenticates on every request instead of caching a session.
- `Cargo.toml` enables the unstable `codegen-backend` Cargo feature and selects `cranelift` for the `dev` profile.
- `package.nix` builds the crate with `rustPlatform.buildRustPackage` on a toolchain assembled by `fenix` that includes the `rustc-codegen-cranelift-preview` component, using the `dev` (`debug`) build profile so the Cranelift backend is actually used, and runs `cargo test` (`doCheck = true`) against the embedded unit tests before packaging succeeds.
