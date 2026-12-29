# Frappe v16 instance helpers

This directory contains unmaintained administrative and operations helper scripts for the Frappe v16 composition. The active composition does not import these helpers.

- `default.nix` imports the helper definitions.
- `my-frappe-helper.nix` packages the CLI dispatcher tool `my-frappe-helper` as a `writeShellApplication` and registers `/etc/my-frappe-helper/bench-targets.conf` containing the configured instance bench and hash paths.
- `my-frappe-helper.sh` provides the bash script entrypoint for `my-frappe-helper`.
- `copy-bench/` contains the `copy-bench` subcommand implementation for migrating bench closures between hosts.
