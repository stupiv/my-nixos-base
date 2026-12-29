---
name: service-module-development
description: Use when developing NixOS service modules or multi-service compositions in this repository.
---

# Service module development

## Workflow

1. Read the relevant agent reference before changing implementation or public options.
2. Treat each named `myOpt.*` instance as a deployment contract. Names may determine units, sockets, containers, secrets, network namespaces, and persistent paths.
3. Review ingress, egress, namespaces, cgroups, readiness, credentials, and persistence as one design.
4. Make required packages, ports, state paths, SOPS values, hostnames, and pass-through options explicit.
5. Register modules in the active import graph and verify that all required imports are wired.
6. Use meaningful application-level readiness checks. A socket or process being present is not sufficient.
7. Preserve upstream service unit settings unless the task explicitly requires a change.
8. Test changes in a consuming host configuration and update the canonical agent reference.

## Security and lifecycle constraints

Keep secrets out of Nix source, logs, and environment variables when the module's systemd credential pattern is available. Keep isolated workload egress restricted to the destinations actually required. Do not put readiness units inside the workload cgroup they must inspect. Consider that sleep-on-idle freezes processes without gracefully stopping them or closing database connections.

## Implementation map

- Service import entry point: `nixos-base/services/default.nix`.
- Composition import entry point: `nixos-base/services/compose/default.nix`.
- Shared composition primitives: `nixos-base/services/proxy-compose.nix`, `nixos-base/services/netns.nix`, `nixos-base/services/sleep-on-idle/`, and the service modules imported by the service entry point.
- Frappe composition: `nixos-base/services/compose/frappe-v16-compose/`.
- Standalone service integrations: `nixos-base/services/message-to-matrix/`, `nixos-base/services/pancake-to-frappe-crm-v16/`, and `nixos-base/services/frappe-crm-note-field/`.

Trace the active imports and option definitions for the specific instance; do not assume every file in a module directory is imported.

## General guidance

- [Repository maintenance](README.md#repository-maintenance)
- [Nix module development](nix-module-development.md)
- [Validation](validation.md)
