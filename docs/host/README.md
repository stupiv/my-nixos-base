# Host integration boundary

This repository exports reusable NixOS modules, not machine configurations. The boundary between this repository and a consuming host is part of the public module contract and should remain explicit when modules are changed.

## Exported modules

The flake exports:

- nixosModules.laptop-base: the shared system layer plus workstation, desktop, and Home Manager modules.
- nixosModules.vps-base: the shared system layer without the laptop desktop profile.

The exported modules receive an inputs module argument. The shared layer depends on sops-nix, nix-index-database, hermes-agent, and oisd; the laptop profile also uses home-manager and nix-flatpak. Optional installation modules use disko, and the Pancake-to-Frappe CRM service uses fenix. Preserve these dependencies and their module-argument wiring when editing the flake.

## Host-owned configuration

Do not move machine-specific values into this repository's reusable defaults. The consuming host owns:

| Concern | Host-owned values |
| --- | --- |
| Identity | networking.hostName, administrator username, password hash, and SSH authorized keys. |
| Hardware and platform | Hardware configuration, nixpkgs.hostPlatform, boot-specific device details, and system.stateVersion. |
| Networking | Public IPv6 address/interface/gateway choice and the DNSCrypt IPv6 behavior option. |
| SSH | An explicit myOpt.openssh.port when SSH is enabled. |
| Packages | Values such as myPkgs.caddy and myPkgs.cloudflared when the corresponding services are enabled. |
| Secrets | Host-specific SOPS files, encrypted values, and provisioning of /var/lib/sops-nix/key.txt. |

The shared layer deliberately requires some of these values instead of supplying plausible but machine-dependent defaults. Keep those requirements visible in option declarations and assertions.

## Evaluation boundary

The repository exports modules rather than host-specific nixosConfigurations. nix flake show confirms the output structure but does not evaluate a complete consuming host. Validate module changes through a representative host evaluation with required packages, hardware options, and secret declarations supplied.

The shared policy also applies timezone Asia/Ho_Chi_Minh, locale en_DK.UTF-8, 400% zram, and a forced empty swapDevices list. Changes to these defaults affect consuming systems and must be treated as compatibility-sensitive.

## Related implementation references

- [Shared system layer](../platform/shared-system/README.md)
- [Laptop profile](../platform/laptop/README.md)
- [VPS profile](../platform/vps/README.md)
- [Package scopes and helpers](../packages/helpers/README.md)
- [Optional installation modules](../operations/install/README.md)
