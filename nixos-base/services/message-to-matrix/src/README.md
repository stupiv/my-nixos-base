# Message-to-Matrix source

`main.rs` contains the Axum Unix-socket server, TOTP verification, Matrix login and message requests, and RFC HOTP/TOTP tests. Outbound Reqwest requests use the system proxy environment injected by the service's Squid-backed network namespace. The server reads credentials from systemd's credential directory and exposes `/send` and `/healthz`.
