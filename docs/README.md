# Contributor documentation

This documentation is for people maintaining and extending my-nixos-base. It records the repository architecture, module contracts, implementation constraints, and the locations of maintained code. It is not a host installation guide or an end-user manual.

## Repository boundaries

- [Host integration boundary](host/README.md): exported module interface and the responsibilities intentionally left to consuming configurations.
- [Platform modules](platform/README.md): shared NixOS policy and the laptop and VPS import graphs.
- [Service modules](services/README.md): service primitives, compositions, lifecycle, readiness, and service-specific implementations.
- [Package and helper layers](packages/README.md): package scopes, overlays, and shared Nix helpers.
- [Installation module internals](operations/README.md): maintenance notes for the optional host-preparation modules.

## Contributor workflows

Agent workflows are maintained separately in [skills/](../skills/README.md). Start with the skill matching the change, then follow its links to the canonical technical references here.

Keep each topic in its own directory with a README.md; category-level README.md files are indexes. When a module contract changes, update its existing topic rather than creating a second explanation.
