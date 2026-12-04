# Laptop Home Manager profile

This directory defines the user-facing profile imported for `myOpt.admin.username` by [`laptop-base/home-manager.nix`](../home-manager.nix). It is not a NixOS system module; system services and hardware settings belong in the surrounding laptop or shared layers.

## Active profile

`default.nix` imports the following profile modules:

- `alacritty.nix` configures the Alacritty terminal.
- `clipboard.nix` enables clipboard persistence and CopyQ.
- `flatpak.nix` enables Flatpak and schedules automatic updates; no Flatpak applications are listed by default.
- `packages.nix` enables Syncthing and installs OnlyOffice, qview, mpv, Zed, Pinta, Flameshot, Resources, KRecorder, and COSMIC Store.
- `xdg.nix` configures XDG user directories, MIME handling, and autostart entries.
- `activitywatch.nix` enables ActivityWatch and uses a locally packaged server plus the `awatcher` package from `pkgs.pkgs-2611`.
- `easyeffects.nix` provides an optional preset, disabled unless `myOpt.easyeffects.enable = true`.

ActivityWatch currently needs `pkgs.pkgs-2611`, and EasyEffects needs `pkgs.pkgs-2605` when enabled. The repository declares the corresponding flake inputs but does not expose either package set as `pkgs` attributes. Supply the scopes in the host or update these modules before relying on them. ActivityWatch's server package is built from an x86_64 Linux AppImage, so that part of the profile is not portable to every architecture declared by the flake.

EasyEffects also relies on the laptop system layer's PipeWire and dconf settings. The profile's Flatpak package list is currently empty; add applications in `packages.nix` or through the Flatpak module as needed.

## Nix daemon settings

Nix daemon settings belong to the NixOS system configuration, not this per-user Home Manager profile. The laptop system layer imports `laptop-base/common/` separately, so its system-level substituters and trusted public keys remain available to Home Manager builds without writing `nix.settings` into the user's configuration. This avoids relying on the administrator being listed in `nix.settings.trusted-users`.

## State and file handling

The NixOS integration sets Home Manager's backup extension to `.backup` and currently derives `home.stateVersion` from `config.system.nixos.release`. Review that state-version policy when integrating the profile; Home Manager state versions are normally kept stable for an installed user.

GUI applications belong in `packages.nix` or in a dedicated profile module. Add system-wide services to the NixOS layers instead.

The parked Zen Browser module is not imported. See [`unmaintained/`](unmaintained/README.md) before attempting to use it. The [laptop README](../README.md) documents the surrounding system configuration.