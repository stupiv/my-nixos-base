# `pkgs.myPkgs` custom package overlay

This directory provides the base infrastructure and custom package definitions made available through the `pkgs.myPkgs` scope.

- `base.nix` initializes the scoped overlay `myPkgs` on nixpkgs using `prev.lib.makeScope`.
- `default.nix` imports `base.nix` and the active package definitions in this directory.
- `valkey-search-v1_3.nix` overlays the Valkey Search 1.3 module package built by `valkey-search-v1_3/package.nix`.
- `message-to-matrix.nix` overlays the [`message-to-matrix`](message-to-matrix/README.md) daemon package, built with a `fenix`-provided Cranelift-enabled Rust toolchain.
- `unmaintained/` contains archived or alternative build attempts.
