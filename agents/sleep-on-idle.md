# Sleep-on-idle service activation

The sleep-on-idle modules expose an application through a systemd socket and freeze the application's cgroup when it has been idle. A client connection wakes the workload; after the proxy's idle timeout expires, the workload is frozen rather than stopped.

## Configure an instance

Instances are declared under `myOpt.sleep-on-idle.<name>`. A TCP-backed example:

```nix
myOpt.sleep-on-idle.demo = {
  endpoints.default = {
    readiness-check.path = "/health";
    origin = {
      host = "127.0.0.1";
      port = 8080;
    };
  };
  set-cgroup-parent = {
    systemd-services = [ "demo.service" ];
    oci-containers = [ ];
    nixos-containers = [ ];
  };
};
```

The endpoint's proxy socket is generated under `/run/sleep-on-idle/` unless overridden. Each endpoint must configure at least one readiness mechanism: `readiness-check.path`, `readiness-check.ExecStart`, or `readyUnits`. The three cgroup-membership lists must also be configured. The idle timeout defaults to 300 seconds and the readiness-service startup timeout defaults to 30 seconds.

A configured `readiness-check.path` generates a curl check against the origin endpoint by default; set `readiness-check.ip-socket` to check a different address or socket. The generated `Type=oneshot` service retries the curl check until it succeeds, then runs any `readiness-check.ExecStart` entries sequentially. `ExecStart` entries use systemd command-line syntax; shell syntax is not interpreted automatically. Multiple entries run in order, and a failed command prevents the proxy from starting. The read-only `readiness-check.enable` option is true when either `path` or `ExecStart` is configured. The generated service is automatically included in `readyUnits`; additional custom readiness services can also be listed there.

Units listed in `endpoints.<name>.readyUnits`, including the generated readiness service, are readiness dependencies only: they must not also be included in any enabled instance's `set-cgroup-parent` membership lists. NixOS evaluation checks this globally, after expanding OCI and NixOS container names to their generated systemd service units.

For OCI and NixOS containers, list container names in the corresponding `set-cgroup-parent` field. OCI containers also receive a `--cgroup-parent` option. Set `endpoints.<name>.netns-id` to place that endpoint's activation socket, proxy service, and generated readiness service in a network namespace. Endpoints sharing a namespace contribute their sockets and services to the same namespace configuration.

## Lifecycle

1. A client connects to the generated socket, causing systemd to start the proxy service.
2. The proxy requires the instance's freeze/thaw service and every configured endpoint readiness dependency. The freeze/thaw service thaws the slice before workload members start; each readiness dependency also thaws the slice in its `ExecStartPre` before running.
3. When configured, the generated readiness service retries its curl check until the endpoint responds successfully, then runs additional `ExecStart` commands in order. The proxy starts only after all readiness dependencies succeed.
4. `systemd-socket-proxyd` forwards traffic to the origin endpoint. When the proxy exits after the idle timeout, systemd stops the now-unneeded freeze/thaw service and freezes the workload slice.

The freeze/thaw service is a non-template `Type=oneshot` unit with `RemainAfterExit=true`. It starts configured workload members and thaws the slice before they start. Each service in `readyUnits` also runs `systemctl thaw <slice>` in `ExecStartPre`, ensuring the slice is thawed before readiness checks execute. The freeze/thaw service freezes the slice in its stop command when the helper is no longer needed.

Unix-socket readiness checks use `curl --unix-socket`, except paths containing `phpfpm`, which use `cgi-fcgi`. TCP checks use curl. The generated readiness service shares the endpoint's network namespace.

Freezing pauses processes; it does not gracefully stop them or close their database connections. Consider application timeouts and connection behavior before placing stateful or non-idempotent workloads in a sleep-on-idle slice. For cross-module use, see [service primitives](service-primitives.md) and [application compositions](application-compositions.md).

## General guidance

See [Service module development](service-module-development.md) and [Validation](validation.md) for the general service workflow and checks.
