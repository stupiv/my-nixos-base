# Unmaintained Frappe modules and helpers

This directory contains `make-frappe-bench.nix`, the container runner (`container-run.nix` and `container-run.sh`), and `helpers/`, including the `my-frappe-helper copy-bench` utility. These components are not imported by the active Frappe v16 composition.

The parked bench module declares its own `myOpt.make-frappe-bench` options and includes its own bench build and read-only handling. Before reusing it, compare its options, storage paths, service ordering, and scripts with the active implementation in the parent directory. Do not import both implementations without first reconciling their overlapping behavior.

See the [active Frappe guide](../README.md) and the [compose overview](../../README.md).
