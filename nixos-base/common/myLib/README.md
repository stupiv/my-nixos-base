# `pkgs.myLib` helpers

This directory builds a small scoped library through Nixpkgs overlays. It is imported by [`nixos-base/common/`](../README.md), making the functions available as `pkgs.myLib` to the shared modules and their consumers.

The current helpers are:

- `splitLastColon`: split a string at its final colon into `host` and `port`; if there is no colon, the port is `null`.
- `bracketIpv6` and `unbracketIpv6`: add or remove square brackets around IPv6 hosts in host-and-port strings.
- `mkEndpointOpt`: define `host`, nullable `port`, and a derived `ip-socket` module option, with a choice of bracketed or unbracketed IPv6 formatting.
- `countTrue`: count the true values in a list.
- `hostFromUrl`: extract the hostname from an HTTPS URL, returning `null` for unsupported URL forms.
- `replaceModules`: build `disabledModules` entries and replacement module paths for a selected nixpkgs source.

These helpers are used by service endpoint, proxy, and module-composition code. Keep their input and formatting behavior consistent when changing them; a small change can affect sockets and URLs across multiple services.