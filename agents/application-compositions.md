# Application compositions

`nixos-base/services/compose/` assembles complete applications from the service modules in the parent directory. The active composition import list is defined by `nixos-base/services/compose/default.nix` and currently includes Frappe v16, Hermes Agent, Keycloak, n8n, and Open WebUI. Depending on the application, a composition combines NixOS containers, Podman OCI containers, systemd units, sockets, secrets, and persistent host directories.

## Common contracts

Each composition exposes instance-specific options under a `myOpt.*-compose` attribute. A configured instance may create supporting service instances, configure SOPS secrets, attach workloads to a network namespace or systemd slice, and publish an endpoint through `proxy-compose` and `sleep-on-idle`.

Before enabling an instance, inspect required packages, ports, state paths, SOPS files, and pass-through settings. Not every option has a safe default. Keep names stable after deployment: they can determine systemd units, container names, sockets, secret keys, and data directories.

## Active compositions

- **Frappe v16** runs a multi-container Frappe/ERPNext stack with readiness-gated startup and active health checks. Its implementation is under `nixos-base/services/compose/frappe-v16-compose/`.
- **Hermes Agent** wires the agent to supporting services and an on-demand endpoint. Its sleep-on-idle endpoint inherits the agent container's `netns-id`, keeping the activation socket and proxy service in the same network namespace. Review required options in `nixos-base/services/compose/hermes-agent-compose.nix` and `nixos-base/services/hermes-agent.nix`.
  Setting `myOpt.hermes-agent.<instance>.tools.hyperframes.enable = true` (default: `false`) installs the routing skill at `skills/hyperframes-bun/SKILL.md` in Hermes home. The skill references upstream HyperFrames skills on `main` and requests Bun commands instead of npm/npx; it does not install runtime dependencies or pin a revision. The skill source and installation logic are in `nixos-base/services/hermes-agent/hyperframes-bun/SKILL.md` and `nixos-base/services/hermes-agent.nix`.
- **Keycloak** composes Keycloak and PostgreSQL in a NixOS container and can publish the service through the shared proxy modules. Its entry point is `nixos-base/services/compose/keycloak-compose.nix`.
- **n8n** runs an OCI container with persistent data directories, a SOPS environment file, readiness checking, and proxy configuration. Its instance options include a required schedule workaround setting; configure the image, hostname, port, paths, and secret explicitly. Its entry point is `nixos-base/services/compose/n8n-oci-compose.nix`.
- **Open WebUI** is configured by `nixos-base/services/compose/open-webui-compose.nix` and integrates the shared Open WebUI service module.

## Related service modules

Standalone service integrations are imported from `nixos-base/services/default.nix`; inspect that file and the relevant module directory to identify active implementations.

Inspect the corresponding composition's options and imports before relying on this overview; the source is authoritative. For general development procedures, see [Service module development](service-module-development.md).
