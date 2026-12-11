# Mock-backend tests

`mock_backends.rs` launches the service binary against local mock Pancake and Frappe HTTP servers and a Unix-socket Matrix endpoint. It checks webhook source-IP enforcement from `CF-Connecting-IP`, rejection of a forged allowlisted `X-Forwarded-For`, lead field mapping, transient Frappe request retries, durable retention of failed webhook events, retry classification, cursor persistence, and delivery of a Matrix alert after a sync error.

Run from the repository root with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`.
