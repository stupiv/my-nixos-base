# Service module architecture

This section is the contributor reference for nixos-base/services/. Service modules are reusable building blocks; compositions combine them into named workloads. A configured instance may create systemd units, sockets, containers, credentials, state paths, network namespaces, and proxy endpoints. Treat instance names and read-only derived options as part of the deployment contract.

## Architecture references

- [Service primitives](primitives/README.md): namespaces, Squid egress, socket proxying, storage, and readiness interfaces.
- [Sleep-on-idle](sleep-on-idle/README.md): socket activation, readiness dependencies, and cgroup freezing.
- [Application compositions](compositions/README.md): composition imports and the contracts shared by multi-service applications.
- [Retired and parked modules](retired/README.md): code outside the active import graph and constraints to check before porting it.

## Service implementation references

- [Frappe v16 composition](frappe-v16/README.md)
- [Message-to-Matrix](message-to-matrix/README.md)
- [Pancake-to-Frappe CRM v16](pancake-to-frappe-crm-v16/README.md)
- [Frappe CRM note field](frappe-crm-note-field/README.md)

## Contribution checklist

When adding or changing a service, inspect its active import path, required options, packages, ports, state paths, SOPS credentials, ingress and egress, readiness, and persistence. Register maintained modules in the appropriate import entry point; keep parked code inactive until it has been ported to the current primitives.

Keep the public option contract and the implementation's lifecycle consistent. Update the relevant topic reference when behavior changes, and test the module through a consuming host evaluation.
