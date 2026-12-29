# Package and helper internals

This section describes the Nix package scopes and helper overlay used by the module implementation. Keep package ownership clear: values declared for consuming hosts are distinct from packages built by this repository.

- [Package scopes and helper functions](helpers/README.md): myPkgs, pkgs.myPkgs, pkgs.myLib, and the Valkey Search package.
- [Host integration boundary](../host/README.md): package values a consuming host must provide.

When changing an overlay or helper, update its canonical reference and test the modules that consume it.
