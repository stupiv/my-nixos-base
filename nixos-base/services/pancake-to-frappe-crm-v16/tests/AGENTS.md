# Mock-backend tests

`webhook.rs` launches the `webhook` binary against local mock Pancake and Frappe HTTP servers and a Unix-socket Matrix endpoint. It checks webhook source-IP enforcement, lead field mapping including the configured CRM Lead Source, date-received mapping with its earliest-date update guard, duplicate creation for leads received before the duration-based cutoff, transient Frappe request retries, duplicate external IDs, durable retention of failed webhook events, and delivery of Matrix alerts with diagnostic context after synchronization errors, including actionable guidance for missing CRM Lead Source records.

`repair.rs` launches the `repair` binary and checks cursor persistence, lead creation and updates across repaired conversations, phone-number reconciliation when a lead already exists before repair starts, diagnostic details from Pancake API errors, alerts for unexpected response shapes, and preservation of both Frappe create and follow-up lookup failures.

`src/lib.rs` unit tests cover credential redaction, bounded HTTP error-body reads, malformed-JSON excerpts, and retry classification.

`common/mod.rs` holds the shared mock servers and request helpers. The two test crates are separate, so `cargo test --test repair` never compiles or runs the webhook cases.

Run from the repository root with `cargo test --manifest-path nixos-base/services/pancake-to-frappe-crm-v16/Cargo.toml`, or add `--test repair` to run only the repair cases.
