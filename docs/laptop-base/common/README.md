# Shared laptop settings

`laptop-base/common/` is imported by both the NixOS laptop module and the Home Manager profile. Its `default.nix` currently imports only `nix.nix`, which adds the Hermes Agent Cachix substituter and its trusted public key.

This directory does **not** define Nixpkgs overlays or populate `pkgs.pkgs-2605` / `pkgs.pkgs-2611`. Those attributes are referenced by the active EasyEffects and ActivityWatch profile modules, respectively, so a laptop host must provide the package scopes or update the consuming modules. The separate `nixpkgs-2605` and `nixpkgs-2611` flake inputs do not create those package attributes automatically.

The extra cache is specific to the laptop layer; the VPS module does not import this directory. If the cache is removed, remove its substituter and trusted key together. See the [laptop guide](../README.md) and [Home Manager guide](../home-manager/README.md).