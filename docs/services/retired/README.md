# Retired and parked service modules

The following modules remain in the repository for reference but are not imported by the active module graph. Their options and wiring may differ from maintained service primitives. Before reusing one, check required flake inputs, package attributes, secrets, network namespaces, cgroups, socket paths, persistence, and readiness; port the module before importing it.

## Standalone service modules

- `camofox-browser.nix` and `cdp.nix` contain older browser/CDP service implementations.
- `hermes-camoufox-playwright.nix` contains an experimental browser integration for Hermes Agent.
- `litellm.nix` contains an earlier LiteLLM service module.
- The legacy CRM note-column Frappe app is retained only to uninstall existing installations during migration. The active note-field manager uses Frappe Server Scripts and `myOpt.frappe-crm-note-field.<name>.field-name`.

## Parked compositions

Older compositions include Camofox Browser, CDP, Chatwoot, a generic template, and WordPress. Reconcile their old service wiring against [service primitives](../primitives/README.md), [sleep-on-idle](../sleep-on-idle/README.md), and the current [composition contracts](../compositions/README.md).

## Parked laptop and package modules

The inactive Zen Browser Home Manager module requires a `zen-browser-flake` input that is not declared by the current repository flake. The parked virtual microphone module hard-codes a machine-specific PipeWire sink. These are documented in the [laptop profile](../../platform/laptop/README.md).

An experimental Valkey Search source build is retained separately from the active package, which extracts the precompiled module from the upstream Valkey bundle. See [package and helper reference](../../packages/helpers/README.md).

Do not import parked modules blindly or assume their behavior is compatible with current interfaces.
