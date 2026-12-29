# VPS profile

`vps-base/` is exported as `nixosModules.vps-base`. It imports the shared [`nixos-base/`](../nixos-base/README.md) layer only; it does not configure a desktop, Home Manager profile, host hardware, or installation disk automatically.

## Configure the host

The consuming host must supply its identity, hardware, networking, platform, hostname, and `system.stateVersion`. Set the required shared options, including:

- `myOpt.admin.username`, `myOpt.admin.hashedPassword`, and `myOpt.admin.authorizedKeys`.
- `myOpt.ipv6.public-address` (use `null` when the shared layer should not configure a static address).
- `myOpt.dnscrypt.ipv6.disable` while DNSCrypt is enabled.
- `myOpt.openssh.port` whenever SSH is enabled.

Provide `myPkgs.caddy` and `myPkgs.cloudflared` if those services are enabled. Supply SOPS files and secret values for each workload, and import [`install/`](../install/README.md) separately only if its disk and hardware preparation modules are appropriate for the machine. Those modules currently contain deliberate evaluation checks; review them before adding the import.

Service workloads are configured as instances under their respective `myOpt.*` options rather than enabled globally by the VPS entry point. Some compositions use Unix-socket ingress, isolated network namespaces, and optional outbound proxy access; configure each service's proxy, egress, secrets, and persistent storage explicitly.

The shared layer also applies opinionated time and memory policies, including the `Asia/Ho_Chi_Minh` timezone, `en_DK.UTF-8` time locale, 400% zram, and a forced empty disk-swap list. Override them deliberately when they do not suit the server.

Start with the [root integration example](../README.md), then consult the [shared-system guide](../nixos-base/README.md) and [services guide](../nixos-base/services/README.md).