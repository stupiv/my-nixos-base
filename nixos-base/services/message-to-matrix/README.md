# Message-to-Matrix

`myOpt.message-to-matrix.<name>` runs a small Rust daemon (`src/main.rs`, built by `package.nix`) that publishes a Unix socket accepting `POST /send` requests and forwards the message body to a fixed Matrix room. A `GET /healthz` endpoint backs the `<serviceName>-ready` oneshot service and the `myOpt.sleep-on-idle` proxy declared by `default.nix`.

## Authentication

Each request must include an `X-Totp-Code` header with a valid RFC 6238 TOTP code (30s step, 6 digits, ±1 step skew) checked against a shared secret. The HMAC-SHA1, SHA-1, base32, and constant-time comparison primitives come from the `hmac`, `sha1`, `base32`, and `constant_time_eq` crates pinned in `Cargo.lock`; only the HOTP/TOTP counter and truncation logic is implemented in `main.rs`.

## Credentials

The Matrix username, password, homeserver URL, and TOTP secret are read from `sops-nix` secrets and handed to the service via systemd `LoadCredential` (under `$CREDENTIALS_DIRECTORY`), never environment variables. The daemon re-authenticates (`POST /_matrix/client/v3/login`) on every `/send` call instead of caching a session token, since the service's cgroup may be frozen by `sleep-on-idle` between calls.

## Build

`package.nix` builds the daemon with a `fenix`-provided Cranelift codegen backend (`buildType = "debug"`, `doCheck = true`) via `pkgs.callPackage ./package.nix { fenix = inputs.fenix.packages.${pkgs.system}; }`, matching the `fenix` flake input declared in the root `flake.nix`. `Cargo.lock` is checked in so the build is fully reproducible from `cargoLock.lockFile` without a network-resolved vendor hash.
