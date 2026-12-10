# Message-to-Matrix

`myOpt.message-to-matrix.<name>` runs an Axum Unix-socket service that accepts `POST /send` requests and forwards their message body to a configured Matrix room. `GET /healthz` backs the generated readiness check and the `myOpt.sleep-on-idle` endpoint.

## Configuration

Each instance requires `enable`, `homeserver-url`, `room-id`, `socket-path`, unique Squid listener ports, and SOPS credential names. The `netns-id`, `squid-id`, and `sleep-on-idle-id` identifiers default to the instance name and can be overridden independently. `readyServiceName` configures the readiness unit and defaults to `${cfg.serviceName}-ready`; `serviceUnit` is a read-only generated option. For example:

```nix
myOpt.message-to-matrix.alerts = {
  enable = true;
  homeserver-url = "https://matrix.example.org";
  room-id = "!room:example.org";
  socket-path = "/run/message-to-matrix-alerts/message-to-matrix.sock";
  sleep-on-idle-id = "alerts";
  netns-id = "alerts";
  squid-id = "alerts";
  squid = {
    http-port = 3128;
    proxy-port = 3129;
  };
  sops = {
    sopsFile = ./secrets/message-to-matrix.json;
    username-key = "matrix-username";
    password-key = "matrix-password";
    totp-secret-key = "matrix-totp-secret";
  };
};
```

The URL must use HTTPS on port 443 with a DNS hostname. The service runs in a network namespace without direct public egress and sends HTTPS through Squid, whose egress ACL allows only the configured homeserver hostname. The generated Squid health check must succeed before the service starts.

## Authentication and credentials

Every request must include an `X-Totp-Code` header with a valid RFC 6238 code (30-second step, six digits, and one adjacent step of skew), checked against the shared secret. The daemon uses the DynamicUser primary group and keeps its origin socket private inside its runtime directory. The Pancake integration exposes the sleep-on-idle proxy socket with mode `0666`; access is permitted at the filesystem layer, while TOTP remains the authorization check for sending messages. The HMAC-SHA1, SHA-1, base32, and constant-time comparison primitives come from the locked `hmac`, `sha1`, `base32`, and `constant_time_eq` crates; the HOTP/TOTP counter and truncation logic is implemented in `src/main.rs`.

The Matrix username, password, and TOTP secret are read from SOPS and passed through systemd `LoadCredential`, never environment variables. The room ID is appended as a single URL path segment, so reserved characters cannot change the request path. The homeserver URL is a required module option. The daemon re-authenticates with `POST /_matrix/client/v3/login` on each `/send` call rather than caching a session token, because `sleep-on-idle` may freeze its cgroup between calls.

## Build

`package.nix` builds with the pinned Fenix nightly toolchain and Cranelift codegen backend (`buildType = "debug"`, `doCheck = true`). Axum 0.8.9 requires Rust 1.80; Reqwest 0.12.23 requires Rust 1.64. The pinned Fenix toolchain is nightly and includes the Cranelift preview component.
