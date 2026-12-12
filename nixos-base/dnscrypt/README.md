# DNSCrypt

This module configures DNSCrypt Proxy as a local encrypted resolver and supplies an OISD domain blocklist. It is imported by the shared NixOS layer and is enabled by default.

## Configuration

Set `myOpt.dnscrypt.ipv6.disable` explicitly; it has no default. The value controls DNSCrypt's IPv6 blocking behavior and is also read by the Cloudflared module when choosing its edge IP version. The laptop profile sets `myOpt.ipv6.public-address = null`, but does not choose this DNS setting for the host.

When enabled, the module:

- Sets NetworkManager's DNS mode to `none`.
- Listens only on `127.0.0.1:53` and `[::1]:53`; the Podman module asserts that these addresses never occupy port 53 on a Podman network gateway, which aardvark-dns binds.
- Requires DNSSEC and unfiltered upstream resolvers, and enables IPv6 resolver servers.
- Reads `domainswild_big.txt` from the pinned `oisd` flake input and writes the configured filter into the Nix store.

The public resolver lists are downloaded and cached at runtime; the OISD blocklist is part of the flake input and changes when that input is updated. The configured filter is store-readable, so do not put secrets in `myOpt.dnscrypt.filter`.

Add extra blocked domains through the lines-valued `myOpt.dnscrypt.filter` option or adjust the DNSCrypt settings in the module. If DNSCrypt is disabled, its NetworkManager DNS override is disabled as well. When `myOpt.dnscrypt.readinessCheck.enable` is true, a oneshot `dnscrypt-proxy-ready.service` waits for DNS resolution on `127.0.0.1:53` before declaring readiness; `myOpt.dnscrypt.readinessCheck.timeout` and `myOpt.dnscrypt.readinessCheck.retrySleep` control the timeout and retry interval in seconds. Cloudflared tunnel services depend on that readiness service when enabled, and on `dnscrypt-proxy.service` otherwise.

See the [shared-system README](../README.md) for the required option and the [services README](../services/README.md) for Cloudflared and other service modules.