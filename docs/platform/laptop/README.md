# Laptop profile

`laptop-base/` is exported as `nixosModules.laptop-base`. It imports the shared [NixOS system layer](../shared-system/README.md), laptop-specific system modules, and a Home Manager profile for the administrator. Hardware configuration and machine identity still belong to the consuming host.

## Desktop and hardware features

- COSMIC is selected by `de.nix`; Plasma 6 is available through `myOpt.plasma6.enable` and defaults to `false`. The modules do not prevent both desktops from being enabled, so choose a display manager and desktop combination deliberately.
- PipeWire, PulseAudio compatibility, dconf, Bluetooth, Steam, AppImage support, and a Wayland-oriented Chromium/Electron setting are configured in separate modules.
- Fcitx5 with the Bamboo Vietnamese input method is enabled by default, and touchpads use natural scrolling.
- TLP uses battery charge thresholds of 75% and 80%; conflicting power-management services are disabled and checked with an assertion.
- `/tmp` is configured as tmpfs. The shared layer enables 400% zram and disables disk swap by default, which can affect memory pressure and hibernation.
- Caddy's firewall opening is disabled by the laptop layer; review firewall rules when a service should be publicly reachable.

The laptop module sets `myOpt.ipv6.public-address = null`, so the shared layer does not configure a static IPv6 address for this profile.

## Home Manager profile

`home-manager.nix` attaches the profile to `myOpt.admin.username`. Configure administrator options before evaluating the laptop profile. Home Manager saves replaced files with the `.backup` extension.

The active profile configures Alacritty, clipboard persistence and CopyQ, Flatpak automatic updates, Syncthing, OnlyOffice, qview, mpv, Zed, Pinta, Flameshot, Resources, KRecorder, COSMIC Store, XDG directories/MIME handling/autostart, and ActivityWatch. EasyEffects has an optional preset and is disabled unless `myOpt.easyeffects.enable = true`. The Flatpak application list is currently empty.

ActivityWatch uses `pkgs.pkgs-2611.awatcher`; EasyEffects requires `pkgs.pkgs-2605.easyeffects` when enabled. This repository declares the corresponding nixpkgs inputs but does not expose either scope as a `pkgs` attribute. The host must provide those package scopes or the modules must be adjusted. ActivityWatch's server package is built from an x86_64 Linux AppImage and is not portable to every architecture declared by the flake. EasyEffects also relies on the laptop system layer's PipeWire and dconf settings.

The integration currently derives `home.stateVersion` from `config.system.nixos.release`. Review that policy; Home Manager state versions are normally kept stable for an installed user.

## Laptop-specific common settings

`laptop-base/common/` is imported by both the NixOS laptop module and the Home Manager profile. It currently imports only `nix.nix`, which adds the Hermes Agent Cachix substituter and trusted public key. It does not define overlays or populate `pkgs.pkgs-2605` / `pkgs.pkgs-2611`; the independent flake inputs do not create those package attributes automatically. If removing the cache, remove its substituter and trusted key together. The VPS module does not import this laptop-specific cache configuration.

## Parked laptop modules

The following modules are not imported by the active profile:

- The parked Zen Browser Home Manager module imports `inputs.zen-browser-flake.homeModules.default`, but the current flake does not declare that input. Restore a compatible input and pass it through module arguments before attempting to enable the module; review the upstream module and nixGL settings too.
- `desktop-mic.nix` exposes an output monitor as a virtual microphone but hard-codes the sink name `alsa_output.pci-0000_00_1f.3.analog-stereo`. Identify the actual sink, make the value configurable if necessary, and test with target applications before reviving it.

The consuming host still supplies hardware configuration, hostname, platform, `system.stateVersion`, and the required shared options. See [host integration](../../host/README.md) and [installation workflow](../../operations/README.md).
