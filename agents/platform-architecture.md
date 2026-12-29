# Platform module architecture

The exported profiles share the policy and services in `nixos-base/`. The profiles differ in their import graphs; hardware, identity, secrets, and host platform remain outside the reusable module library.

The shared layer is imported through `nixos-base/default.nix`; the laptop and VPS entry points are `laptop-base/default.nix` and `vps-base/default.nix`.

For the public module boundary and evaluation requirements, see [Host integration](host-integration.md) and [Nix module development](nix-module-development.md).
