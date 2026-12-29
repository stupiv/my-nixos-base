# Package and helper internals

This section describes the Nix package scopes and helper overlay used by the module implementation. Keep package ownership clear: values declared for consuming hosts are distinct from packages built by this repository.

Package scopes and helpers are implemented under `nixos-base/common/`; inspect the import graph and option definitions there before changing ownership or behavior.

When changing an overlay or helper, update its specific technical reference and test the modules that consume it. Follow the general [Nix module development](nix-module-development.md) and [Validation](validation.md) guidance.
