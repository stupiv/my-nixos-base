# Mock-backend tests

`webhook/tests/webhook.rs` launches the webhook binary against local mock Pancake and Frappe HTTP servers and a Unix-socket Matrix endpoint. It checks webhook source-IP enforcement, lead field mapping, date-received mapping with its earliest-date update guard, duplicate creation for leads received before the duration-based cutoff, transient Frappe request retries, duplicate external IDs, durable retention of failed webhook events, and delivery of a Matrix alert after a sync error.

`repair/tests/repair.rs` launches the repair binary and checks cursor persistence across a conversation-list run.

`common/mod.rs` contains the mock servers and request helpers shared by both integration-test crates.

Run each test crate separately with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/webhook/Cargo.toml` or `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/repair/Cargo.toml`.
