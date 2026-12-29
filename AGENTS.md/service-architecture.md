# Service module architecture

This file is the agent reference for `nixos-base/services/`. Service modules are reusable building blocks; compositions combine them into named workloads. A configured instance may create systemd units, sockets, containers, credentials, state paths, network namespaces, and proxy endpoints. Treat instance names and read-only derived options as part of the deployment contract.

## Import graph

- `nixos-base/services/default.nix` imports the active standalone service modules and the composition entry point.
- `nixos-base/services/compose/default.nix` imports the active application compositions.
- A service's `default.nix` usually imports its implementation modules; inspect it rather than assuming every neighboring file is active.

## Shared implementation areas

- Network namespaces and egress: `nixos-base/services/netns.nix` and `nixos-base/services/squid.nix`.
- Socket activation and cgroup lifecycle: `nixos-base/services/sleep-on-idle/`.
- Application composition imports: `nixos-base/services/compose/default.nix`.

## Agent checklist

When adding or changing a service, inspect its active import path, required options, packages, ports, state paths, SOPS credentials, ingress and egress, readiness, and persistence. Register modules in the appropriate import entry point and verify that all required imports are wired.

Keep the public option contract and the implementation's lifecycle consistent. Update the specific reference for the component when behavior changes, and test the module through a consuming host evaluation. See [Validation](validation.md) for the scope and limitations of available checks.

For general development procedures, see [Service module development](service-module-development.md).
