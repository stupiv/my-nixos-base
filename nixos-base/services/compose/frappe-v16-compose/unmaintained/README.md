# Parked Frappe modules

This directory contains `make-frappe-bench.nix`, an earlier standalone bench-building module. It is not imported by the active Frappe v16 composition and is not a drop-in replacement for that composition.

The parked module declares its own `myOpt.make-frappe-bench` options and includes its own bench build and read-only handling. Before reusing it, compare its options, storage paths, service ordering, and scripts with the active implementation in the parent directory. Do not import both implementations without first reconciling their overlapping behavior.

See the [active Frappe guide](../README.md) and the [compose overview](../../README.md).