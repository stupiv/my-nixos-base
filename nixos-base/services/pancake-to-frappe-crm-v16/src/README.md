# Shared Rust source

`lib.rs` contains the shared Axum Unix-socket webhook and readiness endpoints, durable file-backed webhook queue, retrying Pancake/Frappe HTTP client, lead synchronization, earliest-date-received mapping, duration-gated duplicate creation, cursor repair, IP/CIDR checks, and Matrix notifications. Both isolated Cargo packages expose this shared implementation through their local `src/lib.rs` wrapper, so changes here intentionally affect both binaries.
