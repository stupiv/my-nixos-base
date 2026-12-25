# Service compositions

`nixos-base/services/compose/` assembles complete applications from the service modules in the parent directory. The active import list contains Frappe v16, Hermes Agent, Keycloak, n8n, Open WebUI, and Plausible. Depending on the application, a composition combines NixOS containers, Podman OCI containers, systemd units, sockets, secrets, and persistent host directories.

## Common approach

Each composition exposes instance-specific options under a `myOpt.*-compose` attribute. A configured instance may create supporting service instances, set up SOPS secrets, attach workloads to a network namespace or systemd slice, and publish an endpoint through `proxy-compose` and `sleep-on-idle`.

Before enabling an instance, check the module for required packages, ports, state paths, SOPS files, and pass-through settings. Not every option has a safe default. Keep names stable after deployment: they can determine systemd units, container names, sockets, secret keys, and data directories.

## Active compositions

- **Frappe v16** runs a multi-container Frappe/ERPNext stack with readiness-gated startup and active health checks. Its build, runtime, storage, and read-only deployment behavior are documented in the [Frappe guide](frappe-v16-compose/README.md).
- **Hermes Agent** wires the agent to supporting services and an on-demand endpoint. Its sleep-on-idle endpoint inherits the agent container's `netns-id`, keeping the activation socket and proxy service in the same network namespace. Review its required options in `hermes-agent-compose.nix` and `hermes-agent.nix` before enabling it.
- **Keycloak** composes Keycloak and PostgreSQL in a NixOS container and can publish the service through the shared proxy modules.
- **n8n** runs an OCI container with persistent data directories, a SOPS environment file, readiness checking, and proxy configuration. Its instance options include a required schedule workaround setting; configure the image, hostname, port, paths, and secret explicitly.
- **Open WebUI** composes the upstream Open WebUI and PostgreSQL service modules in one NixOS container. `modules.open-webui` supplies the Open WebUI package, state directory, service ports, and Squid client port; `modules.postgresql` supplies the PostgreSQL package, state directory, and port; `modules.proxy-compose` supplies the public hostname and ingress options. The composition provisions the `open-webui` database and role, uses the `/run/postgresql` Unix socket with PostgreSQL peer authentication, and orders Open WebUI after PostgreSQL setup. Its sleep-on-idle endpoint waits for PostgreSQL's socket readiness unit and checks Open WebUI's `/ready` endpoint; upstream `/ready` checks startup completion and database connectivity ([Open WebUI v0.12.5](https://github.com/open-webui/open-webui/blob/v0.12.5/backend/open_webui/main.py#L3092-L3130)). The composition inherits the service module's existing state bind mount; see the [services guide](../README.md) for its documented `rootidmap`/`DynamicUser` startup risk, which this composition does not resolve.
- **Plausible** runs Plausible, PostgreSQL, and ClickHouse in a NixOS container with `privateNetwork = true` and `privateUsers = "pick"`. The `myOpt.plausible` wrapper, PostgreSQL, and ClickHouse use the shared service modules, inherit the composition's sleep-on-idle and network-namespace identifiers, and use id-mapped persistent paths; the read-only `netns-id` defaults to `null`. An in-container `myOpt.systemd-socket-proxyd` exposes Plausible through an id-mapped Unix socket on the host, and the secret key uses a configurable systemd credential. Configure each wrapper's required package and `stateDir` through its `modules.plausible`, `modules.postgresql`, or `modules.clickhouse` pass-through attribute; set PostgreSQL's port explicitly in its pass-through. The composition enables Plausible's PostgreSQL and ClickHouse setup flags.

The `unmaintained/` directory is not imported. Its older Chatwoot, WordPress, Camofox, CDP, and template compositions require review and porting before reuse; see the [parked modules guide](unmaintained/README.md).

For the reusable network, proxy, and service pieces, see the [services README](../README.md) and [sleep-on-idle README](../sleep-on-idle/README.md).
