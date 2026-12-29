# Host integration

This repository is a reusable NixOS module library, not a complete host configuration. Each consuming host supplies its own hardware, identity, networking, secrets, platform, hostname, and state version.

## Flake outputs and inputs

The flake exports two NixOS modules:

- `nixosModules.laptop-base` combines the shared system layer with workstation, desktop, and Home Manager configuration.
- `nixosModules.vps-base` imports the shared system layer without the laptop desktop profile.

The exported modules use an `inputs` module argument. The shared layer expects `sops-nix`, `nix-index-database`, `hermes-agent`, and `oisd`; the laptop profile also uses `home-manager` and `nix-flatpak`. Enabling Pancake-to-Frappe CRM requires `fenix`. Optional installation modules use `disko`. Declare these dependencies (or compatible aliases) in the consuming flake and pass them through `specialArgs`.

## Example host configuration

This fragment belongs inside the consuming flake's `outputs`. It assumes the listed inputs are available under the expected names:

```nix
nixosConfigurations.example = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  specialArgs = { inherit inputs; };
  modules = [
    inputs.my-nixos-base.nixosModules.vps-base
    ./hardware-configuration.nix
    ({ pkgs, ... }: {
      networking.hostName = "example";
      system.stateVersion = "26.05";

      myOpt.admin = {
        username = "admin";
        hashedPassword = "<password hash>";
        authorizedKeys = [ "ssh-ed25519 <public key>" ];
      };
      myOpt.openssh.port = 22;
      myOpt.ipv6.public-address = null;
      myOpt.dnscrypt.ipv6.disable = true;

      myPkgs = {
        caddy = pkgs.caddy;
        cloudflared = pkgs.cloudflared;
      };
    })
  ];
};
```

Do not copy example credentials or the example state version. Generate a password hash with `mkpasswd`, use the host's SSH public key, and choose `system.stateVersion` based on the host's original installation.

## Required host values

The shared layer intentionally leaves several deployment-specific values to the host:

| Option | Host responsibility |
| --- | --- |
| `myOpt.admin.username` | Administrative account name. |
| `myOpt.admin.hashedPassword` | Password hash for the administrative account. |
| `myOpt.admin.authorizedKeys` | SSH authorized keys; a non-null value enables SSH by default. |
| `myOpt.openssh.port` | Explicit listener port whenever SSH is enabled; defaults to `null`. |
| `myOpt.ipv6.public-address` | Required. Set `null` to skip static IPv6 configuration; otherwise also set `interface` and `gateway`. |
| `myOpt.dnscrypt.ipv6.disable` | Required while DNSCrypt is enabled; controls DNSCrypt IPv6 behavior and Cloudflared edge IP selection. |
| `myPkgs.caddy`, `myPkgs.cloudflared` | Package values required when the respective services are enabled. The option is declared but not populated by this repository. |
| Host identity | Set `networking.hostName`, `nixpkgs.hostPlatform`, hardware configuration, and `system.stateVersion`. |

SSH password authentication and root login are disabled by the shared settings. A non-null authorized-key list enables SSH by default, so set its port explicitly.

The shared layer also applies opinionated defaults: timezone `Asia/Ho_Chi_Minh`, time locale `en_DK.UTF-8`, zram at 400%, and a forced empty `swapDevices` list. Review these policies before relying on hibernation or disk swap.

## Secrets and evaluation

The shared module imports `sops-nix` and expects the age key at `/var/lib/sops-nix/key.txt`. Keep secret files and host-specific secret values in the consuming configuration; never commit decrypted credentials.

Use `nix flake show` to inspect the exported outputs. This repository exports modules rather than ready-to-build `nixosConfigurations`, so evaluate and build an actual host from the consuming flake, for example:

```sh
nixos-rebuild build --flake .#<host>
```

A successful `nix flake show` is not a substitute for evaluating the consuming host with all required options, packages, hardware, and secrets configured.

## Related guides

- [Shared system layer](../platform/shared-system.md)
- [Laptop profile](../platform/laptop.md)
- [VPS profile](../platform/vps.md)
- [Installation workflow](../operations/README.md)
- [Service architecture](../services/README.md)
