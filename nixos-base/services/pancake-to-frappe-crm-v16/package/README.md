# Rust package builder

`package.nix` builds one binary at a time. It takes the selected Cargo manifest, entry point, and integration test from either `webhook/` or `repair/`, together with the shared `src/lib.rs` and `tests/common/mod.rs`. The lockfile is kept here and linked into the selected Cargo root during the patch phase. Files belonging only to the other binary, the Nix modules, and documentation are excluded from the derivation source.
