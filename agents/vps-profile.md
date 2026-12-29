# VPS profile

`vps-base/` is exported as `nixosModules.vps-base`. It imports the shared [NixOS system layer](shared-system.md) only; it does not configure a desktop, Home Manager profile, host hardware, or installation disk automatically.

## Host responsibilities

The consuming host provides its own identity, hardware, networking, platform, hostname, and `system.stateVersion`. Configure the required administrative options, `myOpt.ipv6.public-address`, `myOpt.dnscrypt.ipv6.disable`, and `myOpt.openssh.port` when SSH is enabled. Provide `myPkgs.caddy` and `myPkgs.cloudflared` if those services are enabled.

Supply SOPS files and secret values for each workload. Import the [optional installation modules](installation-maintenance.md) separately only when their disk and hardware preparation settings are appropriate for the server; they currently contain deliberate evaluation checks.

## Service configuration

Service workloads are configured as instances under their respective `myOpt.*` options rather than enabled globally by the VPS entry point. Some compositions use Unix-socket ingress, isolated network namespaces, and optional outbound proxy access. Configure each service's proxy, egress, secrets, and persistent storage explicitly.

The shared layer applies opinionated time and memory policies, including timezone `Asia/Ho_Chi_Minh`, time locale `en_DK.UTF-8`, zram at 400%, and a forced empty disk-swap list. Override deliberately when these do not suit the server.



## General guidance

See [Nix module development](nix-module-development.md), [Host integration](host-integration.md), and [Validation](validation.md) for the general module workflow and host boundary.
