---
name: hermes-agent
description: Use when changing the Hermes Agent composition, instance options, or bundled skills.
---

# Hermes Agent

The composition in `nixos-base/services/compose/hermes-agent-compose.nix` wires Hermes to supporting services and an on-demand endpoint. Its sleep-on-idle endpoint inherits the agent container's `netns-id`, keeping the activation socket and proxy service in the same network namespace. Review the required options and active wiring in the implementation.

## HyperFrames routing skill

`myOpt.hermes-agent.<instance>.tools.hyperframes.enable` defaults to `false`. Setting it to `true` installs the routing skill at `skills/hyperframes-bun/SKILL.md` in Hermes home. The skill references upstream HyperFrames skills on `main` and requests Bun commands instead of npm/npx; it does not install runtime dependencies or pin a revision. When enabled, the container's `hermes-agent` service runs `hermes curator lock hyperframes-bun` in `preStart`, using Hermes' native lock command without replacing the shared `skills/.usage.json`. The source is `nixos-base/services/hermes-agent/hyperframes-bun/SKILL.md`; installation and locking are in `nixos-base/services/hermes-agent.nix`.

For general service development procedures, see [Service module development](service-module-development.md).
