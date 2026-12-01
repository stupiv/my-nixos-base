# Parked service compositions

The modules in `nixos-base/services/compose/unmaintained/` are excluded from the active import list in the parent `default.nix`. The directory contains older or experimental compositions for Camofox Browser, CDP, Chatwoot, and a generic compose template, plus a separate [`wordpress/`](wordpress/README.md) subtree.

These files may use older option names or wiring for network namespaces, cgroups, proxying, and secrets. Re-enabling the directory or importing an individual file is not enough to make a workload compatible with the current service primitives. Review and port each module against the active [compose examples](../README.md), especially the current [`sleep-on-idle`](../../sleep-on-idle/README.md) and proxy modules.

The inactive modules are retained for reference only; they are not part of either exported NixOS profile.