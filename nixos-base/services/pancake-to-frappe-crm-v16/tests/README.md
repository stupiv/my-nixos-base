# Mock-backend tests

`mock_backends.rs` launches the service binary against local mock Pancake and Frappe HTTP servers and a Unix-socket Matrix endpoint. It checks webhook source-IP enforcement, lead field mapping, date-received mapping with its earliest-date update guard, duplicate creation for leads received before a configured cutoff, transient Frappe request retries, durable retention of failed webhook events, retry classification, cursor persistence, and delivery of a Matrix alert after a sync error.

Run from the repository root with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`.
