---
name: service-module-development
description: Use when developing NixOS service modules or multi-service compositions in this repository.
---

# Service module development

## Instance and dependency contracts

- Most workloads are configured as named instances under `myOpt.*`; treat instance names as persistent identifiers because they may determine unit names, sockets, container names, state paths, and secret identifiers.
- Keep deployment-specific values explicit. Document required package values, ports, paths, SOPS keys, hostnames, and pass-through options.
- Register active modules in the appropriate `default.nix`; keep parked modules outside active import lists.
- Use read-only derived options for values repeated by other modules, especially in-container paths and generated unit names.

## Network namespaces and Squid

- Treat namespace, proxy, egress, ingress, and cgroup configuration as one design; review them together.
- For Squid-backed clients, compose through `cfg.modules.squid` and `clients.<service-instance>`. The client key is the service instance name, not necessarily `squid-id`.
- Configure the host listener using `modules.squid.port` and the namespace listener using `squid.proxy-port`.
- Keep the service's `squid-id` distinct when its default sleep-on-idle endpoint would otherwise overlap the application's endpoint.
- Make dependent services require Squid's read-only `readyUnit`; do not invent or duplicate readiness-unit names.
- Restrict each workload's egress to the required FQDNs. Keep secrets out of environment variables and Nix source; use SOPS and systemd credentials where the existing module pattern calls for them.

## Readiness and sleep-on-idle

- A socket being present is not proof that an application is ready. Use an application-level check appropriate to the workload, and cite an upstream source for externally defined health-check paths.
- Configure at least one readiness mechanism for each sleep-on-idle endpoint. Keep readiness dependencies out of the cgroup membership lists they are responsible for checking.
- Ensure readiness units thaw the target slice before probing it. The workload should be frozen only after activation is no longer needed.
- Consider the impact of freezing stateful services and open database connections; sleep-on-idle pauses processes rather than gracefully stopping them.
- Make backup and restore readiness meaningful: verify the service can perform the relevant local operation, not merely that a process or socket exists.

## Container and application constraints

- Preserve upstream service unit settings unless the task explicitly requires changing them. In particular, do not edit upstream systemd unit settings for Open WebUI.
- For Open WebUI, check the current container, id-mapping, socket, and readiness limitations in the [service reference](../../docs/nixos-base/services/README.md) before changing integration behavior.
- For PostgreSQL readiness, prefer its host-side Unix-socket check and explicit `postgres` role over a TCP listener or root process.
- Keep persistent state, sockets, container names, unit names, and SOPS identifiers coordinated across compositions.
- For detailed interfaces and current deployment assumptions, consult the human-facing [services guide](../../docs/nixos-base/services/README.md) and [compose guide](../../docs/nixos-base/services/compose/README.md).
