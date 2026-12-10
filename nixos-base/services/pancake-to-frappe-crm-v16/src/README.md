# Pancake-to-Frappe source

`main.rs` implements the Axum Unix-socket webhook and readiness endpoints, durable file-backed webhook queue, retrying Pancake/Frappe HTTP client, asynchronous lead synchronization, cursor repair, IP/CIDR checks, and Matrix notifications. Webhook events are fsynced before acknowledgement and retained across service restarts; permanent failures and exhausted retries are moved to `.failed` files for manual inspection. Matrix alerts are sent through the configured message-to-matrix Unix socket with a TOTP code.
