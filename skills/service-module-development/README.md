---
name: service-module-development
description: Use when developing NixOS service modules or multi-service compositions in this repository.
---

# Service module development

## Workflow

1. Read the relevant contributor reference before changing implementation or public options.
2. Treat each named `myOpt.*` instance as a deployment contract. Names may determine units, sockets, containers, secrets, network namespaces, and persistent paths.
3. Review ingress, egress, namespaces, cgroups, readiness, credentials, and persistence as one design.
4. Make required packages, ports, state paths, SOPS values, hostnames, and pass-through options explicit.
5. Register maintained modules in the active import graph; keep parked code inactive until it has been ported to current primitives.
6. Use meaningful application-level readiness checks. A socket or process being present is not sufficient.
7. Preserve upstream service unit settings unless the task explicitly requires a change.
8. Test changes in a consuming host configuration and update the canonical contributor reference.

## Security and lifecycle constraints

Keep secrets out of Nix source, logs, and environment variables when the module's systemd credential pattern is available. Keep isolated workload egress restricted to the destinations actually required. Do not put readiness units inside the workload cgroup they must inspect. Consider that sleep-on-idle freezes processes without gracefully stopping them or closing database connections.

## Canonical references

- [Service architecture index](../../docs/services/README.md)
- [Shared service primitives](../../docs/services/primitives/README.md)
- [Application compositions](../../docs/services/compositions/README.md)
- [Sleep-on-idle lifecycle and readiness](../../docs/services/sleep-on-idle/README.md)
- [Frappe v16](../../docs/services/frappe-v16/README.md)
- [Message-to-Matrix](../../docs/services/message-to-matrix/README.md)
- [Pancake-to-Frappe CRM v16](../../docs/services/pancake-to-frappe-crm-v16/README.md)
- [Frappe CRM note fields](../../docs/services/frappe-crm-note-field/README.md)
