# Service primitives

`nixos-base/services/` contains reusable service modules and plumbing used to compose workloads. The active imports include Caddy and Cloudflared integration, Camofox Browser as an OCI workload, ClickHouse, Fastcrw, Frappe CRM note field, Hermes Agent, Keycloak, MariaDB, Open WebUI, PostgreSQL, Plausible, Valkey, SearXNG, rclone automounts, Socat OCI support, Message-to-Matrix, Pancake-to-Frappe CRM, and systemd socket-proxy helpers.

## Network namespaces

`netns.nix` creates named network namespaces and can attach systemd services and sockets, OCI containers, or NixOS containers. Namespace setup runs before socket activation.

`public-egress.ipv4` and `public-egress.ipv6` each take an `address` and `gateway` pair. A family enables itself as soon as either endpoint is set, and evaluation fails with an assertion naming the namespace when only one endpoint is provided. Leave both endpoints unset for workloads whose public egress goes through Squid.

## Socket proxies and ingress

`systemd-socket-proxyd.nix` bridges Unix or TCP sockets to service endpoints; set an endpoint's `netns-id` to place its proxy service and listening socket in a network namespace.

`proxy-compose.nix` connects application endpoints to Caddy and optional Cloudflared ingress. Cloudflared tunnel options are declared under `myOpt.cloudflared.<name>`; `autoStart` defaults to `true`. Set it to `false` to keep the tunnel unit available without starting it automatically.

## Squid and environment injection

`squid.nix` and `set-env-vars.nix` support outbound proxy access for isolated workloads. A Squid instance uses `host` and `port` for its TCP listener and exposes it through a sleep-on-idle Unix socket. Its readiness service probes all configured egress FQDNs in parallel through the TCP listener because the Unix socket proxy waits for readiness before forwarding traffic.

Each `clients.<name>.modules.systemd-socket-proxyd` supplies the client's `netns-id`, `sleep-on-idle-id`, and `proxy.port`; proxy environment variables are injected into workloads in that namespace. Frappe uses the `default` client. Message-to-Matrix and Pancake use the service instance name as the client key. These modules map `squid.proxy-port` to the client's `proxy.port`, merge `modules.squid`, and wait for Squid's read-only `readyUnit`. The host chooses the Squid package.

Review namespace, cgroup, ingress, and egress settings together when composing a service. Restrict each workload's egress to the required FQDNs, and do not add direct public egress as a shortcut around the intended proxy boundary.

## PostgreSQL

`postgresql.nix` exposes read-only `myOpt.postgresql.<name>.readyUnit` as a host-side readiness unit. The persistent data directory and per-instance host socket directory are both bind-mounted with `idmap`; the latter is mounted at `/run/postgresql` inside the container.

The module asserts that PostgreSQL retains `RuntimeDirectory = "postgresql"` and that `unix_socket_directories` is unset or `/run/postgresql`. It also asserts unique container and readiness-unit names, and prevents state and socket directories from colliding between instances. The host readiness unit runs with the host PostgreSQL UID and GID and probes the Unix socket as the explicit `postgres` role. It does not require root, a TCP listener, or a network namespace. The host-side `socketDir` must be a directory beneath `/run`.

## Open WebUI

`open-webui.nix` runs the upstream NixOS service for each `myOpt.open-webui.<name>` in an ephemeral, manually started NixOS container (`open-webui-<name>` by default) with a private user and network namespace. The `netns` option is not supported, so the container has no outside network link.

Set `package` from a host `pkgs` that allows this unfree package, plus `stateDir`, `in-container.port`, and `sleep-on-idle-proxy.port`. The host `stateDir` is bind-mounted with `rootidmap` to `/var/lib/private/<StateDirectory>`. A `systemd-socket-proxyd` inside the container exposes the service at `unix-socket`, which must be in a subdirectory of `/run` and is the origin of the sleep-on-idle endpoint. That endpoint listens on TCP at `sleep-on-idle-proxy.port` and checks `/ready`. The upstream unit and in-container `stateDir` are left unchanged; container assertions check `DynamicUser`, `StateDirectory`, and `stateDir`. Setting `environment` under `modules.services.open-webui` may replace upstream telemetry opt-outs.

**Known risks:** this module has not been evaluated or started. `rootidmap` maps only container root, and a kernel test (Linux 6.1, ext4) rejected `chown` to non-root IDs with `EOVERFLOW`, so the service is expected to fail at startup; `idmap` is the proposed, not yet approved, replacement. The Caddy module requires a Unix socket for the sleep-on-idle proxy, so it should not accept this TCP endpoint. A slow first start may exceed the sleep-on-idle readiness timeout. Do not edit upstream Open WebUI systemd unit settings as a workaround.

## MariaDB

MariaDB root-credential initialization waits for a successful `SELECT 1` over its Unix socket before applying the root password; socket-file presence alone is not used as a readiness check. It then drops the anonymous accounts created by `mysql_install_db`, because for socket connections an anonymous `''@'localhost'` account takes precedence over `'<user>'@'%'` and rejects that user's password.

## Secrets, names, and persistence

Secrets are integrated through `sops-nix`. Supply encrypted secret files and values in the consuming host; do not commit decrypted credentials. Some modules require package values such as `myPkgs.caddy` or `myPkgs.cloudflared`, which the host supplies.

An instance can create service units, sockets, secrets, persistent state paths, and network namespaces. Keep names stable after deployment and coordinate changes to state paths, container names, sockets, unit names, and SOPS identifiers across the composition.

For service activation and readiness behavior, see the sleep-on-idle implementation under `nixos-base/services/sleep-on-idle/`.

## General guidance

See [Service module development](service-module-development.md) and [Validation](validation.md) for the general service workflow and checks.
