# Webhook

`module.nix` defines the webhook systemd service. `Cargo.toml`, `src/main.rs`, and `tests/webhook.rs` form its isolated Cargo package; `src/lib.rs` exposes the shared implementation from the parent `src/` directory. The integration test uses the shared helpers in `../tests/common/mod.rs`.
