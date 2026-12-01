# Caddy compatibility for older NixOS pins

This directory preserves a Caddy option shim for older nixpkgs/NixOS 25.11 configurations. `default.nix` imports `caddy.nix`, which declares `services.caddy.openFirewall`, `httpPort`, and `httpsPort`, then opens the selected TCP ports and the HTTPS UDP port when firewall opening is enabled.

The shim is outside the active import graph. The repository's current nixpkgs pin may already provide these options, so do not import this module alongside upstream declarations without checking for conflicts. If maintaining an older pin, verify the option definitions and firewall behavior against that pin before using the shim.

See the [parked shared-system modules](../README.md), the [active shared-system guide](../../README.md), and the [laptop guide](../../../laptop-base/README.md).