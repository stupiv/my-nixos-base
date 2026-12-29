---
name: nix-module-development
description: Use when adding, changing, reviewing, or debugging NixOS modules in this repository.
---

# Nix module development

## Workflow

1. Identify the exported profile and the closest maintained module before editing.
2. Keep host-specific hardware, identity, networking, secrets, platform, hostname, and state version in the consuming host.
3. Keep project-specific options under `myOpt`; avoid recursive references to the option namespace being defined.
4. Make deployment-specific requirements explicit instead of inventing defaults.
5. Follow the established module structure and validate a representative consuming-host evaluation.

## Style constraints

- Use `example =` rather than `default =` in option descriptions.
- Do not use example paths that create Nix store paths.
- Avoid one-use `let` bindings and fallback expressions such as `or pkgs.redis` when the option should be explicit.
- Prefer `filterAttrs` over `optionalAttrs` for filtering attribute sets.
- Keep `default.nix` focused on imports where that is the established pattern.
- Put assertions in the dedicated assertions module when one exists.
- Use `mkMerge` when combining independently composed definitions.
- Prefer `mkDefault` with assertions over `mkForce` when a default plus a clear constraint expresses the intended contract.
- Expose derived in-container values as read-only options when other modules need to reuse them.
- Add no code comments unless explicitly requested.

Prefer well-maintained Nixpkgs packages and libraries over bespoke implementations. Dependency maintenance and security posture matter, and mature libraries reduce the amount of code that needs review.

## Implementation map

- Exported module entry points: `flake.nix`, `laptop-base/default.nix`, and `vps-base/default.nix`.
- Shared module entry point and import graph: `nixos-base/default.nix`.
- Shared option helpers and package scopes: `nixos-base/common/`.
- Service entry point: `nixos-base/services/default.nix`.

Start at the relevant entry point, follow its imports, and inspect the option declaration and assertions that define the contract. The map is not an exhaustive file list.

## General guidance

- [Host integration boundary](host-integration.md)
- [Validation](validation.md)

A bare `nix flake show` inspects outputs but does not evaluate a complete host; this repository does not define host-specific `nixosConfigurations`. Validate changes in a consuming host configuration.
