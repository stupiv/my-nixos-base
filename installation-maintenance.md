# Installation module maintenance

This section documents the optional modules under install/ for contributors maintaining their implementation and evaluation checks. These modules are not imported by either exported profile and must not be presented as a general installation workflow.

- [Optional installation module internals](installation-modules.md): import boundaries, deliberate evaluation failures, disk-layout declarations, hardware-report inputs, and SOPS provisioning checks.
- [Host integration boundary](host-integration.md): the values that remain the responsibility of consuming configurations.

Changes to this code can be destructive when a consuming host imports the Disko layout. Preserve explicit device selection and review the generated partition table before changing disk declarations.
