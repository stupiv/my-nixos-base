# Parked service modules

This directory holds service modules that are not imported by `nixos-base/services/default.nix`:

- `camofox-browser.nix` and `cdp.nix` contain older browser/CDP service implementations.
- `hermes-camoufox-playwright.nix` contains an experimental browser integration for Hermes Agent.
- `litellm.nix` contains an earlier LiteLLM service module.

They are retained for reference and do not enable workloads by themselves. Their options and wiring may differ from the active service modules and compositions. Before reusing one, check its required flake inputs, package attributes, secrets, network-namespace and cgroup integration, and socket paths; port it to the current service primitives rather than adding an import blindly.

For maintained integrations, start with the active [services guide](../README.md) and [compose guide](../compose/README.md).