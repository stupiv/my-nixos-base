# NixOS services

`nixos-base/services/` contains reusable service modules and the plumbing used to combine them. Its `default.nix` imports the active modules in this directory, [`compose/`](compose/README.md), and [`sleep-on-idle/`](sleep-on-idle/README.md). Experimental and retired compositions live outside the active import graph.

## Shared primitives

- **Network namespaces** (`netns.nix`) create named network namespaces and can attach systemd services and sockets, OCI containers, or NixOS containers. Namespace setup runs before socket activation.
- **Socket proxies** (`systemd-socket-proxyd.nix`) bridge Unix or TCP sockets to service endpoints; set an endpoint's `netns-id` to place its proxy service and listening socket in a network namespace.
- **Sleep-on-idle** activates a proxy on demand, checks application readiness, and freezes the workload's cgroup after the idle timeout. See its [dedicated guide](sleep-on-idle/README.md).
- **Proxy composition** (`proxy-compose.nix`) connects application endpoints to Caddy and optional Cloudflared ingress.
- **Squid and environment injection** (`squid.nix`, `set-env-vars.nix`) support explicitly configured outbound proxy access for isolated workloads.

These are building blocks rather than a single fixed network topology. Review the namespace, cgroup, ingress, and egress settings together when composing a service.

## Included services

The active imports include Caddy and Cloudflared integration, Camofox Browser as an OCI workload, Fastcrw, Hermes Agent, Keycloak, MariaDB, PostgreSQL, Valkey, SearXNG, rclone automounts, Socat OCI support, Message-to-Matrix, and systemd socket-proxy helpers. Camofox Browser's sleep-on-idle endpoint uses the same `netns-id` as its OCI workload. Multi-component applications are assembled under [`compose/`](compose/README.md). Older standalone services are parked in [`unmaintained/`](unmaintained/README.md).

[Message-to-Matrix](message-to-matrix/README.md) (`message-to-matrix/`) runs a Rust daemon, built with a Cranelift codegen backend, behind a `myOpt.sleep-on-idle` Unix-socket proxy. It loads the Matrix username, password, homeserver, and a TOTP shared secret through `sops-nix` and systemd `LoadCredential` (never environment variables), and re-authenticates to the homeserver on every request instead of keeping a session, since its process may be frozen between calls. A client sends `POST /send` with an `X-Totp-Code` header and the message body over the published socket; a companion `<serviceName>-ready` oneshot service polls `GET /healthz` until the daemon is ready.
The active imports include Caddy and Cloudflared integration, Camofox Browser as an OCI workload, Fastcrw, Hermes Agent, Keycloak, MariaDB, PostgreSQL, Valkey, SearXNG, rclone automounts, Socat OCI support, and systemd socket-proxy helpers. The [Pancake to Frappe CRM v16 module](pancake-to-frappe-crm-v16/README.md) accepts webhooks through a Caddy-proxied Unix socket and runs cursor-based repair on a timer. Camofox Browser's sleep-on-idle endpoint uses the same `netns-id` as its OCI workload. Multi-component applications are assembled under [`compose/`](compose/README.md). Older standalone services are parked in [`unmaintained/`](unmaintained/README.md).

MariaDB's root-credential initialization waits for a successful `SELECT 1` over its Unix socket before applying the root password; socket-file presence alone is not used as a readiness check. It then drops the anonymous accounts that `mysql_install_db` creates, because for connections over the socket an anonymous `''@'localhost'` takes precedence over `'<user>'@'%'` and rejects that user's password.

Most modules expose instances under a `myOpt.*` attribute set. Configure the instance name and its required options in the consuming host; adding an instance can create units, sockets, secrets, state paths, or network namespaces using that name. Treat names as persistent identifiers when changing a deployed configuration.

Secrets are integrated through `sops-nix`. Supply the secret files and values in the host configuration; do not commit decrypted credentials. Some modules also require package values such as `myPkgs.caddy` or `myPkgs.cloudflared`, which the host must provide.

## Adding a service

Register new modules in this directory's `default.nix` or in the relevant composition entry point. Prefer the closest active example, declare and document required options, and test the module in a consuming host configuration. Keep workload persistence and startup behavior explicit; an `autoStart = false` container may rely on socket activation or another service to start it.

See the [shared-system guide](../README.md) for inherited policy and the [root README](../../README.md) for host integration.