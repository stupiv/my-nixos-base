# Pancake-to-Frappe source

`main.rs` implements the Axum Unix-socket webhook and readiness endpoints, asynchronous lead synchronization, cursor repair, IP/CIDR checks, and Matrix notifications. Reqwest sends Pancake and Frappe HTTPS requests through the Squid proxy environment. Matrix alerts are sent through the configured message-to-matrix Unix socket with a TOTP code.
