# Installation modules

The files in `install/` are optional host-preparation modules. Neither exported flake module imports them, so include this directory explicitly from the consuming host only after reviewing the settings below.

## Current state

The import list in `default.nix` includes preparation checks as well as configuration:

- `disko-config.nix` defines a disk layout and requires `myOpt.disk.id` and `myOpt.disk.device`.
- `hardware-configuration.nix` reads `install/facter.json` and throws during evaluation if the report is missing.
- `nixos-hardware.nix` currently throws until a hardware-specific module is selected.
- `reminders.nix` currently throws until the SOPS age key is provisioned at `/var/lib/sops-nix/key.txt`.
- `stateVersion.nix` is only a placeholder; set `system.stateVersion` in the host configuration.

Before using this directory, generate the hardware report, select the appropriate hardware modules, provision the key, and update the import list to remove or replace the completed tripwires. Do not remove a check until its requirement has actually been satisfied.

## Disk layout

`disko-config.nix` creates a GPT disk with:

- A 1 MiB BIOS boot partition (`EF02`).
- A 500 MiB EFI system partition (`EF00`) mounted at `/boot` as VFAT.
- A Btrfs partition using the remaining space, with `/root` mounted at `/` and `/nix` mounted at `/nix`.

GRUB is configured for removable EFI media and the module disables EFI variable writes. The partitioning module is destructive: verify `myOpt.disk.device` and back up the target before applying it. The required disk options are:

```nix
myOpt.disk = {
  id = "main";
  device = "/dev/disk/by-id/<your-disk>";
};
```

Use a stable device path appropriate to the machine; do not copy the example device name without checking it.

## Hardware and secrets

From this directory, generate the Facter report with the `nixos-anywhere` hardware-config command:

```sh
nixos-anywhere --generate-hardware-config nixos-facter ./facter.json
```

Keep the resulting report with the host configuration it describes. Select the correct module from `inputs.nixos-hardware.nixosModules` in `nixos-hardware.nix`, then verify that it does not conflict with generated filesystem or boot declarations.

The shared NixOS layer uses the SOPS age key at `/var/lib/sops-nix/key.txt`. Install and verify that key before removing the reminder import. The host must also define its initial `system.stateVersion` and all required values listed in the [root README.md](../README.md).

## Deployment checklist

1. Confirm the target device, firmware mode, and backups.
2. Generate and review the machine's `facter.json`.
3. Select the machine's hardware module and reconcile filesystem declarations.
4. Provision the SOPS age key and host secrets.
5. Set `system.stateVersion` and required host options.
6. Evaluate the host before applying the disko configuration.

Read the [shared system guide](../nixos-base/README.md) for the GRUB, SOPS, and host-option conventions.