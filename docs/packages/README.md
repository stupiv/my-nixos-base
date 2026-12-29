# Packages and shared helpers

The package and helper layers expose project-specific values to the shared NixOS modules. The host remains responsible for providing package values that are declared but not populated by this repository.

- [Package scopes and helper functions](helpers.md): `myPkgs`, `pkgs.myPkgs`, `pkgs.myLib`, and the Valkey Search package.
- [Host integration](../host/README.md): package values required by enabled services.
