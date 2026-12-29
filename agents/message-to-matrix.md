# Message-to-Matrix

`myOpt.message-to-matrix.<name>` runs an Axum Unix-socket service that accepts `POST /send` requests and forwards their message body to a configured Matrix room. `GET /healthz` backs the generated readiness check and the `myOpt.sleep-on-idle` endpoint.

## Configuration

Each instance requires `enable`, `homeserver-url`, `room-id`, `socket-path`, unique Squid listener ports, and SOPS credential names. The `netns-id`, `squid-id`, and `sleep-on-idle-id` identifiers default to the instance name and can be overridden independently. `readyServiceName` configures the readiness unit and defaults to `${cfg.serviceName}-ready`; `serviceUnit` is a read-only generated option.

Set the host listener with `modules.squid.port` and the namespace listener with `squid.proxy-port`. Supply the Squid package through `modules.squid.package` or directly on the host’s `myOpt.squid` instance. The client key is the service instance name, not `squid-id`. Use a distinct `squid-id` so Squid’s default sleep-on-idle endpoint does not overlap the service endpoint. For example:

```nix
myOpt.message-to-matrix.alerts = {
  enable = true;
  homeserver-url = "https://matrix.example.org";
  room-id = "!room:example.org";
  socket-path = "/run/message-to-matrix-alerts/message-to-matrix.sock";
  sleep-on-idle-id = "alerts";
  netns-id = "alerts";
  squid-id = "squid-alerts";
  squid.proxy-port = 3129;
  modules.squid.port = 3128;
  sops = {
    sopsFile = ./secrets/message-to-matrix.json;
    username-key = "matrix-username";
    password-key = "matrix-password";
    totp-secret-key = "matrix-totp-secret";
  };
};
```

The URL must use HTTPS on port 443 with a DNS hostname. The service runs in a network namespace without direct public egress and sends HTTPS through Squid, whose egress ACL allows only the configured homeserver hostname. The service waits for Squid’s `readyUnit` before starting.

## Authentication and credentials

Every request must include an `X-Totp-Code` header with a valid RFC 6238 code (30-second step, six digits, and one adjacent step of skew), checked against the shared secret. The daemon uses the DynamicUser primary group and keeps its origin socket private inside its runtime directory. The runtime directory is the parent folder of `socket-path`, created when the unit starts and removed when it stops. The Pancake integration exposes the sleep-on-idle proxy socket with mode `0666`; access is permitted at the filesystem layer, while TOTP remains the authorization check for sending messages. The HMAC-SHA1 and SHA-1 primitives come from the locked `hmac` 0.13.0 and `sha1` 0.11.0 crates; RFC 4648 base32 decoding uses `data-encoding` 2.11.1, and constant-time comparison uses `constant_time_eq` 0.6.2. The HOTP/TOTP counter and truncation logic is implemented in `src/main.rs`.

The Matrix username, password, and TOTP secret are read from SOPS and passed through systemd `LoadCredential`, never environment variables. The room ID is appended as a single URL path segment, so reserved characters cannot change the request path. The homeserver URL is a required module option. The daemon re-authenticates with `POST /_matrix/client/v3/login` on each `/send` call rather than caching a session token, because `sleep-on-idle` may freeze its cgroup between calls.

## Build

`package.nix` builds with the pinned Fenix nightly toolchain and Cranelift codegen backend (`buildType = "debug"`, `doCheck = true`). The Rust package source fileset contains the Cargo manifests and implementation files under `src/`; service modules and agent reference files are outside the Rust source hash. Axum 0.8.9 remains the latest stable Axum release. Reqwest 0.13.5, HMAC 0.13.0, SHA-1 0.11.0, and Tokio 1.54.1 require Rust 1.85 or newer, which the pinned Fenix nightly satisfies. Reqwest uses Rustls' platform verifier and system-proxy support, relying on the host's system CA trust store. The package sets `dontCargoUseSystemLibs = true` because Nixpkgs 26.11 otherwise forces `aws-lc-sys` to link against its system AWS-LC package; the crate therefore compiles its bundled AWS-LC.


## Source layout

`src/main.rs` contains the Axum Unix-socket server, TOTP verification, Matrix login and message requests, and RFC HOTP/TOTP tests. Outbound Reqwest requests use the system proxy environment injected by the service's Squid-backed network namespace. The server reads credentials from systemd's credential directory and exposes `/send` and `/healthz`.

## General guidance

See [Rust service development](rust-service-development.md), [Service module development](service-module-development.md), and [Validation](validation.md) for the general implementation workflow and checks.
