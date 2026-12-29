# my-nixos-base

Reusable NixOS modules for laptop and VPS configurations. This repository exports modules rather than complete machine configurations; consuming hosts provide their own hardware, identity, networking, secrets, and state version.

## Start here

- [Host integration](docs/host/README.md)
- [Platform profiles](docs/platform/README.md)
- [Service architecture](docs/services/README.md)
- [Installation workflow](docs/operations/README.md)
- [Packages and shared helpers](docs/packages/README.md)

The [documentation index](docs/README.md) organizes human-facing reference material by topic. Agent workflows live in [skills/](skills/README.md) and link to the relevant docs rather than maintaining separate copies of technical reference information.

## Flake outputs

- `nixosModules.laptop-base` combines the shared system layer with workstation, desktop, and Home Manager configuration.
- `nixosModules.vps-base` imports the shared system layer without the laptop desktop profile.
