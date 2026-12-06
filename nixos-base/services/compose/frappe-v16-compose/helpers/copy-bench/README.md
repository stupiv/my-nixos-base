# `my-frappe-helper copy-bench`

This directory provides the implementation of the `copy-bench` subcommand of `my-frappe-helper`, which transfers a built Frappe bench Nix store closure and hash marker between hosts.

- `package.nix` packages `my-frappe-helper-copy-bench` as a `writeShellApplication` with runtime inputs `coreutils`, `gawk`, `nix`, `openssh`, and `rsync`.
- `copy-bench.sh` is the primary orchestrator that validates arguments, checks target preflight, exports the closure, runs rsync, and invokes remote receive.
- `preflight-tmp.sh` validates the target instance and creates and inspects the target temporary staging directory over SSH.
- `preflight-target.sh` performs privileged root preflight checks on the target host before file transfer begins.
- `transfer-session.sh` maintains the authenticated SSH session and coordinates target staging file allocation.
- `receive-bench.sh` receives the transferred archive, verifies its checksum and size, imports the closure into the Nix store, and updates GC roots.
