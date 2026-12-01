# Laptop profile

`laptop-base/` is exported as `nixosModules.laptop-base`. It imports [`nixos-base/`](../nixos-base/README.md), laptop-specific system modules, and a Home Manager profile for the administrator. Hardware configuration and machine identity still belong to the consuming host.

## Desktop and hardware features

The laptop module enables a selection of desktop and device features:

- COSMIC is selected by `de.nix`; Plasma 6 is available through `myOpt.plasma6.enable` and defaults to `false`. The modules do not prevent both desktops from being enabled, so choose a display manager and desktop combination deliberately.
- PipeWire, PulseAudio compatibility, dconf, Bluetooth, Steam, AppImage support, and a Wayland-oriented Chromium/Electron setting are configured in separate modules.
- Fcitx5 with the Bamboo Vietnamese input method is enabled by default, and touchpads use natural scrolling.
- TLP is configured with battery charge thresholds of 75% and 80%; conflicting power-management services are disabled and checked with an assertion.
- `/tmp` is configured as a tmpfs. The shared layer also enables 400% zram and disables disk swap by default, which can affect memory pressure and hibernation.
- Caddy's firewall opening is disabled by the laptop layer; review firewall rules if a service should be publicly reachable.

The laptop module sets `myOpt.ipv6.public-address = null`, so the shared layer does not configure a static IPv6 address for this profile.

## Home Manager

`home-manager.nix` attaches the profile in [`home-manager/`](home-manager/README.md) to `myOpt.admin.username`. Configure the administrator options before evaluating the laptop profile. Home Manager saves replaced files with the `.backup` extension.

The parked modules in [`unmaintained/`](unmaintained/README.md) and `home-manager/unmaintained/` are not imported.

## Important package-set requirement

The active Home Manager `activitywatch.nix` module uses `pkgs.pkgs-2611.awatcher`, but this repository does not define a `pkgs-2611` package scope. The laptop profile therefore needs the host to provide that scope or the module to be adjusted before it can evaluate. Enabling EasyEffects also requires `pkgs.pkgs-2605.easyeffects`; that scope is not configured here either. See [`common/`](common/README.md) for details.

## Host integration

The consuming host still supplies hardware configuration, hostname, platform, `system.stateVersion`, and the required shared options. Import [`install/`](../install/README.md) separately if using its disk and hardware preparation modules, and review its deliberate evaluation checks first.

For the shared services and system policy, see [`nixos-base/`](../nixos-base/README.md). For the user profile's applications and defaults, see [`home-manager/`](home-manager/README.md).