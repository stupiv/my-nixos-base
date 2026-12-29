# Installation module internals

The install/ tree contains optional host-preparation modules. Neither exported profile imports it. This page documents the import graph, evaluation guards, and safety constraints for agents maintaining those modules; it is not a machine-installation procedure.

## Import boundary

The directory entry point is default.nix. Its imports are deliberately explicit, and some imported modules stop evaluation until host-specific preparation has been completed. Keep this directory opt-in: importing it from laptop-base or vps-base would turn host-specific preparation into a requirement for every consumer.

## Module responsibilities

| Module | Agent-relevant contract |
| --- | --- |
| disko-config.nix | Defines the GPT, BIOS boot, EFI, and Btrfs layout. Requires myOpt.disk.id and myOpt.disk.device. |
| hardware-configuration.nix | Reads facter.json and fails evaluation if the hardware report is absent. |
| nixos-hardware.nix | Fails evaluation until a hardware-specific module is selected. |
| reminders.nix | Fails evaluation until the SOPS age key exists at /var/lib/sops-nix/key.txt. |
| stateVersion.nix | Placeholder only; the consuming host owns system.stateVersion. |

These failures are intentional checks, not incomplete defaults. When changing them, preserve the invariant they enforce and ensure the replacement check covers the same requirement.

## Disk layout contract

disko-config.nix describes a GPT disk with a 1 MiB BIOS boot partition (EF02), a 500 MiB EFI system partition (EF00) mounted at /boot as VFAT, and a Btrfs partition using the remaining space. Btrfs mounts the top-level subvolumes /root at / and /nix at /nix.

GRUB is configured for removable EFI media, and the module disables EFI variable writes. Disk declarations are destructive when applied by a consuming host. Keep the target device explicit, preserve the stable by-id contract, and review the generated partition table whenever this layout changes.

## Hardware and secret prerequisites

The hardware module consumes a Facter JSON report associated with the host configuration. The hardware-specific module selection must be reconciled with generated filesystem and boot declarations; duplicate or conflicting declarations should be resolved in the host rather than hidden in a generic profile.

The shared system layer expects the SOPS age key at /var/lib/sops-nix/key.txt. The reminder module makes that dependency visible during evaluation. Do not weaken or remove the check unless key provisioning is enforced elsewhere in the consuming configuration.

The host also owns the initial system.stateVersion and the values listed in [host integration](host-integration.md).

## Maintenance guidance

- Keep install/ opt-in and separate from the exported laptop and VPS module graphs.
- Keep destructive device selection explicit; do not introduce a plausible disk default.
- Keep hardware reports and host-specific secrets outside generic reusable defaults.
- Preserve deliberate evaluation failures until the associated host requirement is satisfied by another explicit mechanism.
- Update this reference when the import list, layout, or evaluation guards change.

## General guidance

See [Nix module development](nix-module-development.md), [Host integration](host-integration.md), and [Validation](validation.md) for the general module workflow and host boundary.
