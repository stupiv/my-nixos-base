# my-nixos-base

Human-facing project and host-integration guide. Agent workflows are maintained separately under `../skills/`.

Reusable NixOS modules for building laptop and VPS configurations. This repository is a module library, not a complete host configuration: each consuming host must provide its own hardware, identity, networking, secrets, and state version.

## Flake outputs

The flake exports two NixOS modules:

- `nixosModules.laptop-base` combines the shared system layer with workstation, desktop, and Home Manager configuration.
- `nixosModules.vps-base` imports the shared system layer without the laptop desktop profile.

The modules do not import `install/` automatically. That directory contains optional, machine-specific installation configuration and currently includes deliberate evaluation tripwires; read its [README.md](install/README.md) before importing it.

## Use from a host flake

Add this repository as an input and include the desired module in a host configuration. The exported modules use an `inputs` module argument: the shared layer expects `sops-nix`, `nix-index-database`, `hermes-agent`, and `oisd`; the laptop profile also uses `home-manager` and `nix-flatpak`. Enabling the Pancake-to-Frappe integration additionally requires `fenix`. Declare those dependencies (or aliases following the module flake's inputs) in the consuming flake and pass them through `specialArgs`. The optional installation modules also use `disko`.

The following is a NixOS configuration fragment inside the consuming flake's `outputs`. It assumes the listed flake inputs are available under their expected names:

```nix
nixosConfigurations.example = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  specialArgs = { inherit inputs; };
  modules = [
    inputs.my-nixos-base.nixosModules.vps-base
    ./hardware-configuration.nix
    ({ pkgs, ... }: {
      networking.hostName = "example";
      system.stateVersion = "26.05"; # Choose and retain the value for this host.

      myOpt.admin = {
        username = "admin";
        hashedPassword = "<password hash>";
        authorizedKeys = [ "ssh-ed25519 <public key>" ];
      };
      myOpt.openssh.port = 22;
      myOpt.ipv6.public-address = null;
      myOpt.dnscrypt.ipv6.disable = true;

      # These packages are not populated by the shared module itself.
      myPkgs = {
        caddy = pkgs.caddy;
        cloudflared = pkgs.cloudflared;
      };
    })
  ];
};
```

Do not copy example credentials or the example state version blindly. Generate a password hash with `mkpasswd`, use your own SSH public key, and choose `system.stateVersion` based on the host's original installation.

## Host values to review

The shared layer declares several values without defaults. Configure them in the consuming host:

- `myOpt.admin.username`, `myOpt.admin.hashedPassword`, and `myOpt.admin.authorizedKeys` define the administrative user. A non-null `authorizedKeys` value enables SSH by default.
- `myOpt.openssh.port` should be set whenever SSH is enabled; its default is `null`.
- `myOpt.ipv6.public-address` must be set. Use `null` to skip the module's static IPv6 address and gateway configuration; provide `interface` and `gateway` when configuring a static address.
- `myOpt.dnscrypt.ipv6.disable` has no default while DNSCrypt is enabled by default. Choose it explicitly; it affects DNS IPv6 blocking and Cloudflared's edge IP selection.
- `myPkgs.caddy` and `myPkgs.cloudflared` must be provided if the corresponding services are enabled. `myPkgs` is declared as a package map but this repository does not fill it in.
- Set the host platform, hostname, hardware configuration, and `system.stateVersion` downstream.

The shared system also sets defaults such as the `Asia/Ho_Chi_Minh` timezone, `en_DK.UTF-8` time locale, 400% zram, and an empty forced disk-swap list. Review these policies for each machine, especially before relying on hibernation or disk swap.

## Repository map

| Path | Purpose |
| --- | --- |
| [`nixos-base/`](nixos-base/README.md) | Shared NixOS settings, DNS, terminal tools, and services. |
| [`laptop-base/`](laptop-base/README.md) | Desktop, laptop hardware, and Home Manager additions. |
| [`vps-base/`](vps-base/README.md) | Minimal server entry point. |
| [`install/`](install/README.md) | Optional disk layout, hardware detection, and installation reminders. |
| [`nixos-base/services/`](nixos-base/services/README.md) | Service modules and shared workload primitives. |
| [`nixos-base/services/message-to-matrix/`](nixos-base/services/message-to-matrix/README.md) | TOTP-gated Matrix messaging over a Unix socket, with Squid-restricted HTTPS egress. |
| [`nixos-base/services/pancake-to-frappe-crm-v16/`](nixos-base/services/pancake-to-frappe-crm-v16/README.md) | Cloudflare Tunnel-published, source-IP-checked, Squid-restricted Pancake-to-Frappe CRM v16 sync with independently configurable webhook and repair units and Matrix error alerts. |
| [`nixos-base/services/unmaintained/`](nixos-base/services/unmaintained/README.md) | Parked service modules. |
| [`nixos-base/services/compose/`](nixos-base/services/compose/README.md) | Multi-service application configurations. |
| [`nixos-base/terminal/`](nixos-base/terminal/README.md) | System-wide shell and command-line tools. |
| [`laptop-base/home-manager/`](laptop-base/home-manager/README.md) | The laptop administrator's Home Manager profile. |

The shared layer also exposes helper functions through `pkgs.myLib`. Its `myPkgs` option only declares the package-map type; hosts provide the actual package values.

## Evaluation

Use `nix flake show` to inspect this flake's outputs. It exports modules rather than ready-to-build `nixosConfigurations`, so evaluate and build a host from the consuming flake, for example with `nixos-rebuild build --flake .#<host>`. The repository does not include a host-specific hardware profile or secrets.

For encrypted secrets, the shared module imports `sops-nix` and expects the age key at `/var/lib/sops-nix/key.txt`. Define secret files and host-specific values in the consumer. See the [installation guide](install/README.md) before importing the optional installation modules.