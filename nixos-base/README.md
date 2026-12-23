# Shared NixOS system layer

`nixos-base/` provides the common system configuration imported by both exported flake modules. It brings in shared helpers, DNSCrypt, service modules, terminal tools, and system-wide policy. The inactive [`unmaintained/`](unmaintained/README.md) subtree is not part of the import graph.

## Included configuration

The active imports cover:

- Administrative user creation, OpenSSH policy, and reusable user/group module configuration.
- GRUB/EFI defaults, firmware, NetworkManager, IPv6, time and locale settings.
- Nix flakes, trusted users and substituters; `nix-ld`; SOPS; and Podman pruning.
- A dual-stack Podman default network (`172.25.0.0/16` and `fda4:8a96:3871::/64`, both randomly chosen outside the ranges `netns.nix` draws from) with DNS enabled, so rootful containers get an IPv6 route and resolve through the host resolver instead of falling back to IPv4-only public DNS. An assertion fails evaluation if `dnscrypt-proxy` listens on port 53 of a Podman gateway while Podman DNS is enabled.
- DNSCrypt with the repository's blocklist, plus terminal and service modules.
- Systemd shell checks, core-dump policy, VM variants and zram swap settings.

Several defaults are opinionated. The timezone is `Asia/Ho_Chi_Minh`, the time locale is `en_DK.UTF-8`, zram is set to 400%, and `swapDevices` is forced to an empty list. Review these settings for each host, particularly when configuring another timezone, disk swap, or hibernation.

## User and group module configuration

`myOpt.users-and-groups` defines logical groups whose `modules.<module>` settings are inherited by their members. A user's own `modules.<module>` settings override inherited values, and `ids.<module>` supplies both `uid` and `gid` to that module's per-user instance. Generated instances are named after the user.

For example, a shared Hermes Agent composition can be configured once and specialized per user:

```nix
myOpt.users-and-groups = {
  groups.common.modules.hermes-agent-compose = {
    # Shared Hermes Agent composition options.
  };
  users.alice = {
    groups = ["common"];
    modules.hermes-agent-compose.sops = {
      envFile.key = "alice-hermes-env";
    };
    ids.hermes-agent-compose = 1001;
  };
};
```

## Required host configuration

Set the following in the consuming host:

- `myOpt.admin.username`, `myOpt.admin.hashedPassword`, and `myOpt.admin.authorizedKeys`.
- `myOpt.ipv6.public-address`. Use `null` to skip static IPv6 configuration; when setting an address, also set `myOpt.ipv6.interface` and `myOpt.ipv6.gateway`.
- `myOpt.dnscrypt.ipv6.disable`, because DNSCrypt is enabled by default and this option has no default.
- `system.stateVersion`, `networking.hostName`, `nixpkgs.hostPlatform`, and the machine's hardware configuration.

If `authorizedKeys` is non-null, SSH is enabled by default. Supply a usable key list and set `myOpt.openssh.port` whenever SSH is enabled; the port option defaults to `null`. SSH password authentication and root login are disabled by the shared settings.

The shared layer declares `myPkgs` as an attribute set of packages but does not populate it. Provide `myPkgs.caddy` or `myPkgs.cloudflared` when enabling those respective services. See the [root guide](../README.md) for a host example.

## Service and helper directories

- [`dnscrypt/`](dnscrypt/README.md) configures the encrypted local resolver and blocklist.
- [`services/`](services/README.md) contains service instances and workload primitives.
- [`terminal/`](terminal/README.md) configures system-wide command-line tools.
- [`common/`](common/README.md) documents the shared package and helper options.
- [`common/myLib/`](common/myLib/README.md) adds helper functions such as endpoint and IPv6 formatting to `pkgs.myLib`.
- `common/myPkgs.nix` declares the `myPkgs` package-map option; host configurations supply its values.

The [`install/`](../install/README.md) modules are not imported here. Add them separately only after completing their host-specific preparation steps.