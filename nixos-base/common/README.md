# Shared package and helper options

`nixos-base/common/` is imported by the shared system layer. Its `default.nix` brings in the `myLib` helper scope and declares two host-facing options:

- `myC` is an unrestricted configuration value; no active shared module currently reads it.
- `myPkgs` is an attribute set of packages. This repository declares the option but does not populate it; set package values in the consuming host when a module needs them. In particular, the Caddy and Cloudflared package wrappers read `myPkgs.caddy` and `myPkgs.cloudflared` when those services are enabled.

The `myLib` overlay adds project helpers to `pkgs.myLib`; see [`myLib/`](myLib/README.md) for the available functions. The [`laptop-base/common/`](../../laptop-base/common/README.md) directory is separate and currently adds an extra binary cache for laptop configurations.