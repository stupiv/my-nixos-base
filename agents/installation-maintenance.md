# Installation module maintenance

This section documents the optional modules under `install/` for agents maintaining their implementation and evaluation checks. These modules are not imported by either exported profile and must not be presented as a general installation workflow.

The implementation and import boundary are defined in `install/default.nix` and the modules under `install/`. Host-specific values remain the responsibility of consuming configurations.

Changes to this code can be destructive when a consuming host imports the Disko layout. Preserve explicit device selection and review the generated partition table before changing disk declarations.

For general procedures, see [Nix module development](nix-module-development.md), [Host integration](host-integration.md), and [Validation](validation.md).
