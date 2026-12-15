# NixOS services

`nixos-base/services/` contains reusable service modules and the plumbing used to combine them. Its `default.nix` imports the active modules in this directory, [`compose/`](compose/README.md), and [`sleep-on-idle/`](sleep-on-idle/README.md). Experimental and retired compositions live outside the active import graph.

## Shared primitives

- **Network namespaces** (`netns.nix`) create named network namespaces and can attach systemd services and sockets, OCI containers, or NixOS containers. Namespace setup runs before socket activation. `public-egress.ipv4` and `public-egress.ipv6` each take an `address` and `gateway` pair: a family enables itself as soon as either endpoint is set, and evaluation fails with an assertion naming the namespace when only one endpoint is provided. Leave both endpoints unset for namespaces whose workloads egress through Squid.
- **Socket proxies** (`systemd-socket-proxyd.nix`) bridge Unix or TCP sockets to service endpoints; set an endpoint's `netns-id` to place its proxy service and listening socket in a network namespace.
- **Sleep-on-idle** activates a proxy on demand, checks application readiness, and freezes the workload's cgroup after the idle timeout. See its [dedicated guide](sleep-on-idle/README.md).
- **Proxy composition** (`proxy-compose.nix`) connects application endpoints to Caddy and optional Cloudflared ingress.
- **Squid and environment injection** (`squid.nix`, `set-env-vars.nix`) support outbound proxy access for isolated workloads. A Squid instance uses `host` and `port` for its TCP listener and exposes it through a sleep-on-idle Unix socket. The readiness service probes all configured egress FQDNs in parallel through the TCP listener because the Unix socket proxy waits for readiness before forwarding traffic. Each `clients.<name>.modules.systemd-socket-proxyd` supplies the client's `netns-id`, `sleep-on-idle-id`, and `proxy.port`; proxy environment variables are injected into workloads in that namespace. Frappe uses the `default` client. Message-to-Matrix and Pancake use the service instance name as the client key. All three map `squid.proxy-port` to the client’s `proxy.port`, merge `modules.squid`, and wait for Squid’s `readyUnit`. The host chooses the Squid package.

These are building blocks rather than a single fixed network topology. Review the namespace, cgroup, ingress, and egress settings together when composing a service.

## Included services

The active imports include Caddy and Cloudflared integration, Camofox Browser as an OCI workload, ClickHouse, Fastcrw, Frappe CRM note field, Hermes Agent, Keycloak, MariaDB, PostgreSQL, Plausible, Valkey, SearXNG, rclone automounts, Socat OCI support, Message-to-Matrix, Pancake-to-Frappe CRM, and systemd socket-proxy helpers. Camofox Browser's sleep-on-idle endpoint uses the same `netns-id` as its OCI workload. Multi-component applications are assembled under [`compose/`](compose/README.md). Older standalone services are parked in [`unmaintained/`](unmaintained/README.md).

[Message-to-Matrix](message-to-matrix/README.md) (`message-to-matrix/`) runs an Axum Unix-socket service with a Reqwest client and Cranelift-built binary. Each instance requires a homeserver URL, room ID, socket path, Squid ports, and SOPS keys; its network namespace, Squid, and sleep-on-idle identifiers default to the instance name and can be overridden separately. Username, password, and TOTP secret use systemd `LoadCredential`; the HTTPS client uses Squid with egress restricted to the configured homeserver. Clients send `POST /send` with an `X-Totp-Code` header and a message body; `GET /healthz` backs readiness and the sleep-on-idle endpoint.

[Frappe CRM note field](frappe-crm-note-field/README.md) (`frappe-crm-note-field/`) installs a managed latest-note Long Text field on CRM Leads and Deals for a selected Frappe v16 Compose instance. Configure `myOpt.frappe-crm-note-field` independently and set `frappe-v16-compose-id` to the target composition name; its migration hooks manage the custom fields and FCRM Note Server Scripts.

[Pancake to Frappe CRM v16](pancake-to-frappe-crm-v16/README.md) (`pancake-to-frappe-crm-v16/`) synchronizes leads through an Axum Unix-socket webhook and Reqwest API client, with cursor repair on a timer. Its network namespace, Squid, sleep-on-idle, and proxy-compose instances are independently configurable, as are the webhook and repair units. Cloudflare Tunnel publishes the webhook directly through the sleep-on-idle Unix socket without Caddy; the Rust service checks the `CF-Connecting-IP` header against Pancake’s source-IP allowlist. The service and repair unit have no direct public egress and use Squid restricted to the Pancake and Frappe hostnames. Existing duplicate external IDs are rejected, and a unique-key conflict during concurrent creation triggers a lookup before updating the record that won the insert. Webhook and repair synchronization errors are sent to a configured Message-to-Matrix instance over its Unix socket.

MariaDB's root-credential initialization waits for a successful `SELECT 1` over its Unix socket before applying the root password; socket-file presence alone is not used as a readiness check. It then drops the anonymous accounts that `mysql_install_db` creates, because for connections over the socket an anonymous `''@'localhost'` takes precedence over `'<user>'@'%'` and rejects that user's password.

Most modules expose instances under a `myOpt.*` attribute set. Configure the instance name and its required options in the consuming host; adding an instance can create units, sockets, secrets, state paths, or network namespaces using that name. Treat names as persistent identifiers when changing a deployed configuration.

Secrets are integrated through `sops-nix`. Supply the secret files and values in the host configuration; do not commit decrypted credentials. Some modules also require package values such as `myPkgs.caddy` or `myPkgs.cloudflared`, which the host must provide. Cloudflared tunnel options are declared under `myOpt.cloudflared.<name>`; `autoStart` defaults to `true`. Set it to `false` to keep the tunnel unit available without starting it automatically.

## Adding a service

Register new modules in this directory's `default.nix` or in the relevant composition entry point. Prefer the closest active example, declare and document required options, and test the module in a consuming host configuration. Keep workload persistence and startup behavior explicit; an `autoStart = false` container may rely on socket activation or another service to start it.

See the [shared-system guide](../README.md) for inherited policy and the [root README](../../README.md) for host integration.