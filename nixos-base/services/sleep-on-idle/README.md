# Sleep-on-idle service activation

The sleep-on-idle modules expose an application through a systemd socket and freeze the application's cgroup when it has been idle. A client connection wakes the workload; after the proxy's idle timeout expires, the workload is frozen rather than stopped.

## Configure an instance

Instances are declared under `myOpt.sleep-on-idle.<name>`. A TCP-backed example is:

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

The endpoint's proxy socket is generated automatically under `/run/sleep-on-idle/` unless overridden. Each endpoint must configure at least one readiness mechanism: `readiness-check.path`, `readiness-check.ExecStart`, or `readyUnits`. The three cgroup-membership lists must also be configured. The idle timeout defaults to 300 seconds and the readiness-service startup timeout defaults to 30 seconds.

A configured `readiness-check.path` generates a curl check against the origin endpoint by default; set `readiness-check.ip-socket` to check a different address or socket. The generated `Type=oneshot` service retries the curl check until it succeeds, then runs any `readiness-check.ExecStart` entries sequentially. `ExecStart` entries use systemd command-line syntax; shell syntax is not interpreted automatically. Multiple entries run in order, and a failed command prevents the proxy from starting. Custom readiness services can instead be listed in `readyUnits`.

Units listed in `endpoints.<name>.readyUnits` and the generated readiness service are readiness dependencies only: they must not also be included in any enabled instance's `set-cgroup-parent` membership lists. NixOS evaluation checks this globally, after expanding OCI and NixOS container names to their generated systemd service units.

For OCI containers and NixOS containers, list the container names in the corresponding `set-cgroup-parent` field. OCI containers also receive a `--cgroup-parent` option. Set `endpoints.<name>.netns-id` to place that endpoint's activation socket, proxy service, and generated readiness service in a network namespace. Endpoints sharing a namespace contribute their sockets and services to the same namespace configuration.

Each instance also exposes a `<sliceName>.target`, with `sliceName` defaulting to the instance name. The target starts the units listed in `set-cgroup-parent` and the instance-specific freeze/thaw service. Those same member units have `PartOf=<sliceName>.target`, so restarting the target restarts the whole group. The target is not enabled at boot. The freeze/thaw service is a non-template `Type=oneshot` unit with `RemainAfterExit=true`; it is ordered before the workload members and configured readiness units, so thaw completes before either can start. Its stop command freezes the slice when the helper is no longer needed.

## Lifecycle

1. A client connects to the generated socket, causing systemd to start the proxy service.
2. The proxy requires the instance's freeze/thaw service and every configured endpoint readiness dependency. The thaw operation completes before the configured `readyUnits` and generated readiness service run; custom readiness units retain their own dependencies on workload services.
3. When configured, the generated readiness service retries its curl check until the endpoint responds successfully, then runs any additional `ExecStart` commands in order. The proxy starts only after all readiness dependencies succeed.
4. `systemd-socket-proxyd` forwards traffic to the origin endpoint. When the proxy exits after the idle timeout, systemd stops the now-unneeded freeze/thaw service and freezes the workload slice.

Unix-socket readiness checks use `curl --unix-socket`, except paths containing `phpfpm`, which use `cgi-fcgi`. TCP checks use curl. The generated readiness service shares the endpoint's network namespace.

Freezing pauses processes; it does not gracefully stop them or close their database connections. Consider application timeouts and connection behavior before placing stateful or non-idempotent workloads in a sleep-on-idle slice. See the [services guide](../README.md) and [compose guide](../compose/README.md) for consumers.
