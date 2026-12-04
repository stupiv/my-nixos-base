# Shared laptop settings

`laptop-base/common/` is imported by both the NixOS laptop module and the Home Manager profile. Keep settings shared by both layers here; Nix daemon configuration belongs in `laptop-base/nix.nix`, which is imported only by the NixOS laptop module.

This directory does **not** define Nixpkgs overlays or populate `pkgs.pkgs-2605` / `pkgs.pkgs-2611`. Those attributes are referenced by the active EasyEffects and ActivityWatch profile modules, respectively, so a laptop host must provide the package scopes or update the consuming modules. The separate `nixpkgs-2605` and `nixpkgs-2611` flake inputs do not create those package attributes automatically.

The Hermes Agent Cachix substituter and its trusted key are configured by `laptop-base/nix.nix`, not by this shared directory. The VPS module does not import the laptop layer. See the [laptop guide](../README.md) and [Home Manager guide](../home-manager/README.md).