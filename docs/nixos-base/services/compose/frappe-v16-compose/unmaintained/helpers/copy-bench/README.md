# `my-frappe-helper copy-bench`

This unmaintained directory implements the `copy-bench` subcommand, which copies a built Frappe bench and its hash marker from the source Nix store to another host, staging the copy under `--target-tmp-dir` before importing it into the target Nix store.

- `package.nix` packages `my-frappe-helper-copy-bench` with runtime inputs `coreutils`, `nix`, `openssh`, `rsync`, and `util-linux`.
- `copy-bench.sh` validates arguments, resolves the configured source instance, copies the bench tree and hash marker with `rsync`, and coordinates target finalization.
- `preflight-instance.sh` validates the target instance configuration over SSH, prepares `--target-tmp-dir`, and reports the staging paths.
- `preflight-target.sh` checks target path ownership and permissions before the copy begins.
- `transfer-session.sh` maintains the authenticated SSH session for privileged target operations.
- `receive-bench.sh` imports the staged bench into the target Nix store, registers its GC root, installs the hash marker, removes the staged copy, and rolls back an incomplete GC-root update.

The helper writes nothing on the source host: it reads the bench from the Nix store directly. Interrupted copies leave the staged bench in `--target-tmp-dir`; rerunning reuses it and repeats target finalization.
