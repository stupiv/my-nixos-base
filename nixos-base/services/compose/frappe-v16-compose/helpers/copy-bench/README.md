# `my-frappe-helper copy-bench`

This directory implements the `copy-bench` subcommand, which transfers a built Frappe bench Nix store closure and its hash marker between hosts without creating an export archive.

- `package.nix` packages `my-frappe-helper-copy-bench` with runtime inputs `coreutils`, `nix`, `openssh`, and `util-linux`.
- `copy-bench.sh` validates arguments, checks the configured instances, copies the closure with `nix copy`, and coordinates target finalization.
- `preflight-instance.sh` validates the target instance configuration over SSH without creating a staging directory.
- `preflight-target.sh` checks target path ownership and permissions before store copying begins.
- `transfer-session.sh` maintains the authenticated SSH session for privileged target operations.
- `receive-bench.sh` verifies the copied store path, registers its GC root, installs the hash marker, and rolls back an incomplete GC-root update.

The target SSH user must be trusted by the target Nix daemon. Interrupted copies log their active phase; rerunning retries missing store paths and repeats target finalization.
