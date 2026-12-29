# Application compositions

`nixos-base/services/compose/` assembles complete applications from the service modules in the parent directory. The active import list contains Frappe v16, Hermes Agent, Keycloak, n8n, and Plausible. Depending on the application, a composition combines NixOS containers, Podman OCI containers, systemd units, sockets, secrets, and persistent host directories.

## Common contracts

Each composition exposes instance-specific options under a `myOpt.*-compose` attribute. A configured instance may create supporting service instances, configure SOPS secrets, attach workloads to a network namespace or systemd slice, and publish an endpoint through `proxy-compose` and `sleep-on-idle`.

Before enabling an instance, inspect required packages, ports, state paths, SOPS files, and pass-through settings. Not every option has a safe default. Keep names stable after deployment: they can determine systemd units, container names, sockets, secret keys, and data directories.

## Active compositions

- **Frappe v16** runs a multi-container Frappe/ERPNext stack with readiness-gated startup and active health checks. See [Frappe v16](../frappe-v16/README.md) for its build, runtime, storage, readiness, and read-only deployment behavior.
- **Hermes Agent** wires the agent to supporting services and an on-demand endpoint. Its sleep-on-idle endpoint inherits the agent container's `netns-id`, keeping the activation socket and proxy service in the same network namespace. Review required options in `hermes-agent-compose.nix` and `hermes-agent.nix`.
- **Keycloak** composes Keycloak and PostgreSQL in a NixOS container and can publish the service through the shared proxy modules.
- **n8n** runs an OCI container with persistent data directories, a SOPS environment file, readiness checking, and proxy configuration. Its instance options include a required schedule workaround setting; configure the image, hostname, port, paths, and secret explicitly.
- **Plausible** runs Plausible, PostgreSQL, and ClickHouse in a NixOS container with `privateNetwork = true` and `privateUsers = "pick"`. The `myOpt.plausible` wrapper, PostgreSQL, and ClickHouse use shared service modules, inherit the composition's sleep-on-idle and network-namespace identifiers, and use id-mapped persistent paths; the read-only `netns-id` defaults to `null`. An in-container `myOpt.systemd-socket-proxyd` exposes Plausible through an id-mapped Unix socket on the host, and the secret key uses a configurable systemd credential. Configure each wrapper's required package and `stateDir` through its `modules.plausible`, `modules.postgresql`, or `modules.clickhouse` pass-through attribute; set PostgreSQL's port explicitly in its pass-through. The composition enables Plausible's PostgreSQL and ClickHouse setup flags.

## Related service modules

Some services are standalone modules rather than full compositions:

- [Message-to-Matrix](../message-to-matrix/README.md) provides a TOTP-gated Matrix notification socket.
- [Pancake-to-Frappe CRM v16](../pancake-to-frappe-crm-v16/README.md) provides a webhook and scheduled repair pipeline.
- [Frappe CRM note field](../frappe-crm-note-field/README.md) extends a selected Frappe migration container.
- [Service primitives](../primitives/README.md) documents PostgreSQL, MariaDB, Open WebUI, ingress, egress, and shared readiness behavior.

## Parked compositions

The unmaintained directory is not imported. Its older Chatwoot, WordPress, Camofox, CDP, and template compositions require review and porting before reuse. They may use old option names or wiring for namespaces, cgroups, proxying, and secrets. Importing one file is not enough to make it compatible with current service primitives. The WordPress module is especially incomplete: it has no `default.nix`, uses separate plugin/theme fetch helpers, and needs its PHP-FPM socket, health-check, persistence, database, proxy, and activation wiring revalidated.

Treat parked code as reference material, not as maintained deployment recipes. See [retired services](../retired/README.md) before reviving any inactive module.
