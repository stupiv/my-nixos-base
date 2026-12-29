# Service module architecture

This file is the agent reference for nixos-base/services/. Service modules are reusable building blocks; compositions combine them into named workloads. A configured instance may create systemd units, sockets, containers, credentials, state paths, network namespaces, and proxy endpoints. Treat instance names and read-only derived options as part of the deployment contract.

## Architecture references

- [Service primitives](service-primitives.md): namespaces, Squid egress, socket proxying, storage, and readiness interfaces.
- [Sleep-on-idle](sleep-on-idle.md): socket activation, readiness dependencies, and cgroup freezing.
- [Application compositions](application-compositions.md): composition imports and the contracts shared by multi-service applications.

## Service implementation references

- [Frappe v16 composition](frappe-v16-composition.md)
- [Message-to-Matrix](message-to-matrix.md)
- [Pancake-to-Frappe CRM v16](pancake-to-frappe-crm-v16.md)
- [Frappe CRM note field](frappe-crm-note-field.md)

## Agent checklist

When adding or changing a service, inspect its active import path, required options, packages, ports, state paths, SOPS credentials, ingress and egress, readiness, and persistence. Register modules in the appropriate import entry point and verify that all required imports are wired.

Keep the public option contract and the implementation's lifecycle consistent. Update the relevant topic reference when behavior changes, and test the module through a consuming host evaluation.
