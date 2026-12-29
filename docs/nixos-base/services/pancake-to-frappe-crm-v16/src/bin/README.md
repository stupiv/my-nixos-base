# Binaries

`webhook.rs` serves the Pancake webhook on the Unix socket and drains the durable queue. `repair.rs` runs one cursor-based conversation repair pass and reports failures to Message-to-Matrix.

They share `../lib.rs` and take the same flags; neither accepts a `serve`/`repair` mode argument.
