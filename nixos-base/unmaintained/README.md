# Parked shared-system modules

This directory contains NixOS modules that are not imported by `nixos-base/default.nix`:

- `mesa-opencl.nix` is an optional Rusticl/OpenCL configuration. Its `myOpt.mesa-opencl.enable` option defaults to `false`; enabling it also requires a `RUSTICL_ENABLE` value. Confirm that the chosen driver and Mesa package support the requested configuration before using it.
- [`2511/`](2511/README.md) contains an older Caddy option compatibility module for NixOS 25.11-era pins.

The files are retained as references and do not affect either exported module unless a host imports them explicitly. Check the active [shared-system imports](../README.md) before changing the import graph.