# Platform module architecture

The two exported profiles share the policy and services in nixos-base/. The profiles differ in their import graphs; hardware, identity, secrets, and host platform remain outside the reusable module library.

- [Shared NixOS layer](shared-system/README.md): common imports, defaults, assertions, and host-facing options.
- [Laptop profile](laptop/README.md): workstation modules, Home Manager integration, package-set assumptions, and parked modules.
- [VPS profile](vps/README.md): server entry point and its relation to the shared layer.

For the public module boundary and evaluation requirements, see [host integration](../host/README.md).
