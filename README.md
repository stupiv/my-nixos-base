# my-nixos-base

Reusable NixOS modules for laptop and VPS configurations. This repository exports modules rather than complete machine configurations; consuming hosts provide their own hardware, identity, networking, secrets, and state version.

## Start here

- [Host integration and required options](docs/README.md)
- [Shared NixOS system layer](docs/nixos-base/README.md)
- [Laptop profile](docs/laptop-base/README.md)
- [VPS profile](docs/vps-base/README.md)
- [Service modules and compositions](docs/nixos-base/services/README.md)
- [Optional installation modules](docs/install/README.md)

## Flake outputs

- `nixosModules.laptop-base` combines the shared system layer with workstation, desktop, and Home Manager configuration.
- `nixosModules.vps-base` imports the shared system layer without the laptop desktop profile.

See [docs/](docs/README.md) for human-facing documentation. Agent workflows are maintained as reusable skills under [skills/](skills/README.md).
