# Service architecture and application guides

Service modules are reusable building blocks. Most expose named instances under `myOpt.*`; a configured instance may create systemd units, sockets, containers, secrets, state paths, network namespaces, and proxy endpoints. Treat instance names as persistent identifiers after deployment.

## Architecture

- [Service primitives](primitives.md): namespaces, Squid egress, socket proxying, storage, and core service behavior.
- [Sleep-on-idle](sleep-on-idle.md): socket activation, readiness gating, and cgroup freezing.
- [Application compositions](compositions.md): multi-service applications and current active import graph.

## Application-specific references

- [Frappe v16 composition](frappe-v16.md)
- [Message-to-Matrix](message-to-matrix.md)
- [Pancake-to-Frappe CRM v16](pancake-to-frappe-crm-v16.md)
- [Frappe CRM note field](frappe-crm-note-field.md)

Older implementations and parked modules are summarized in [retired services](retired.md).

## Adding a service

Register new modules in `nixos-base/services/default.nix` or in the relevant composition entry point. Follow the closest maintained example, declare and document required options, and test the module in a consuming host configuration.

Before enabling a workload, inspect required packages, ports, state paths, SOPS files, pass-through settings, ingress/egress, readiness, and persistence. Not every option has a safe default. Keep workload persistence and startup behavior explicit; an `autoStart = false` container may rely on socket activation or another service to start it.

Keep human-facing explanations and operational contracts in `docs/`. Keep development procedures in `skills/`; the [service development skill](../../skills/service-module-development/SKILL.md) links to these references.
