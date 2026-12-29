# Package scopes and shared helpers

## Host-provided packages: `myPkgs`

`nixos-base/common/` declares two host-facing values:

- `myC` is an unrestricted configuration value; no active shared module currently reads it.
- `myPkgs` is an attribute set of packages. This repository declares the option but does not populate it; the consuming host supplies values required by enabled services. In particular, the Caddy and Cloudflared package wrappers read `myPkgs.caddy` and `myPkgs.cloudflared`.

The laptop profile's separate `laptop-base/common/` directory adds a Hermes Agent Cachix substituter and trusted public key; it does not create the `pkgs.pkgs-2605` or `pkgs.pkgs-2611` package scopes.

## Custom package overlay: `pkgs.myPkgs`

`nixos-base/common/myPkgs/` provides a package scope initialized with `prev.lib.makeScope`. Its `default.nix` imports the base overlay and active package definitions.

The active Valkey Search 1.3 package extracts the precompiled `valkeysearch.so` module from the upstream `valkey/valkey-bundle` container image, runs `autoPatchelfHook` against OpenSSL, zlib, c-ares, and systemd, and packages it for `x86_64-linux` and `aarch64-linux`. The Frappe Helpdesk integration can use `pkgs.myPkgs.valkey-search-v1_3` as a package providing Redis Search when its cache server is Valkey. The package exports `minimumValkeyVersion`; the Frappe module asserts that the selected Valkey server version meets it. Valkey Search 1.3.0 requires Valkey 9.1.0 or newer.

An inactive build attempt under the parked package modules builds from source with CMake and static protobuf, gtest, and abseil. It is retained for reference; the active package uses the precompiled upstream bundle.

## Helper overlay: `pkgs.myLib`

`nixos-base/common/myLib/` builds a small scoped library through Nixpkgs overlays. The current helpers are:

- `splitLastColon`: split a string at its final colon into `host` and `port`; if there is no colon, the port is `null`.
- `bracketIpv6` and `unbracketIpv6`: add or remove square brackets around IPv6 hosts in host-and-port strings.
- `mkEndpointOpt`: define `host`, nullable `port`, and a derived `ip-socket` module option, with a choice of bracketed or unbracketed IPv6 formatting.
- `countTrue`: count true values in a list.
- `hostFromUrl`: extract the hostname from an HTTPS URL, returning `null` for unsupported URL forms.
- `replaceModules`: build `disabledModules` entries and replacement module paths for a selected nixpkgs source.

These helpers are used by service endpoint, proxy, and module-composition code. Keep their input and formatting behavior consistent when changing them; a small change can affect sockets and URLs across multiple services.
