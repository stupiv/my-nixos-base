# Parked Home Manager modules

This directory contains `zen-browser.nix`, which is not imported by the active profile. It defines a `myOpt.zen-browser` toggle, enables the upstream Zen Browser Home Manager module, and provides options for autostart and default-browser registration.

The module imports `inputs.zen-browser-flake.homeModules.default`, but the current repository flake does not declare a `zen-browser-flake` input. It cannot be enabled as-is: restore or provide a compatible input and pass it through the module arguments, then review the upstream module and nixGL settings before adding it to the active profile.

See the [active Home Manager profile](../README.md) and the [laptop system guide](../../README.md).