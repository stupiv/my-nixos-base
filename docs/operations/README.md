# Installation and operations

The repository exports reusable modules, not an installer or machine-specific host profile. The modules in `install/` are optional host-preparation configuration and are not imported automatically by either exported NixOS module.

- [Installation module workflow](install.md): disk layout, hardware detection, SOPS key provisioning, and deployment checklist.
- [Host integration](../host/README.md): required host values and flake example.
- [Service architecture](../services/README.md): workload readiness, persistence, network isolation, and ingress/egress.
