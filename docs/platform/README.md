# Platform profiles

The platform modules share the policy and services in `nixos-base/`. The consuming host remains responsible for machine-specific identity, hardware, networking, secrets, platform, and `system.stateVersion`.

- [Shared NixOS layer](shared-system.md): common policy and host options.
- [Laptop profile](laptop.md): workstation-specific system settings and Home Manager.
- [VPS profile](vps.md): server entry point and server-specific integration notes.

For the full host flake example and required values, see [host integration](../host/README.md).
