# Scheduled repair

`module.nix` defines the one-shot repair service, and `timer.nix` schedules it. `Cargo.toml`, `src/main.rs`, and `tests/repair.rs` form its isolated Cargo package; `src/lib.rs` exposes the shared implementation from the parent `src/` directory. The integration test uses the shared helpers in `../tests/common/mod.rs`.
