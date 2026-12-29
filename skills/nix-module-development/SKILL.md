---
name: nix-module-development
description: Use when adding, changing, reviewing, or debugging NixOS modules in this repository.
---

# Nix module development

## Project structure

- The flake exports reusable `nixosModules.laptop-base` and `nixosModules.vps-base` modules; it does not define host-specific `nixosConfigurations`.
- The laptop and VPS entry points share `nixos-base/`. Host hardware, platform, hostname, secrets, identity, and `system.stateVersion` belong to the consuming host.
- Custom project options belong under `myOpt`. Avoid definitions that recursively refer to the option namespace being constructed.
- The host supplies values for the `myPkgs` package map; its declaration does not populate packages.

## Style and option design

- Follow the nearest maintained module and preserve established project patterns.
- Use `example =` rather than `default =` in option descriptions.
- Do not use example paths that create Nix store paths.
- Avoid one-use `let` bindings and fallback expressions such as `or pkgs.redis` when the option should be explicit.
- Prefer `filterAttrs` over `optionalAttrs` for filtering attribute sets.
- Keep a composition's `default.nix` focused on imports where that is the established pattern.
- Put assertions in the dedicated assertions module when one exists.
- Use `mkMerge` when combining independently composed definitions.
- Prefer `mkDefault` with assertions over `mkForce` when a default plus a clear constraint expresses the intended contract.
- Make required values explicit; do not invent defaults for deployment-specific paths, identifiers, secrets, package sets, or external resources.
- Expose derived in-container values as read-only options when other modules need to reuse them.
- Add no code comments unless explicitly requested.

## Dependencies and validation

Prefer well-maintained Nixpkgs packages and libraries over bespoke implementations. A dependency's maintenance and security posture matters, and using a mature library reduces the amount of code that needs review.

For changes to exported modules, validate with a representative consuming-host evaluation. A bare `nix flake show` only inspects the flake outputs; it does not evaluate a complete host because the repository does not provide one. Check required host options and package values in the [host integration guide](../../docs/README.md).

Update the relevant [NixOS documentation](../../docs/nixos-base/README.md) when module behavior or required configuration changes.
