# Sleep-on-idle service activation

The sleep-on-idle modules expose an application through a systemd socket and freeze the application's cgroup when it has been idle. A client connection wakes the workload; after the proxy's idle timeout expires, the workload is frozen rather than stopped.

## Configure an instance

Instances are declared under `myOpt.sleep-on-idle.<name>`. A TCP-backed example is:

```nix
myOpt.sleep-on-idle.demo = {
  health-check.path = "/health";
  endpoints.default.origin = {
    host = "127.0.0.1";
    port = 8080;
  };
  set-cgroup-parent = {
    systemd-services = [ "demo.service" ];
    oci-containers = [ ];
    nixos-containers = [ ];
  };
};
```

The endpoint's proxy socket is generated automatically under `/run/sleep-on-idle/` unless overridden. `health-check.path` and the three cgroup-membership lists must be configured. The idle timeout defaults to 300 seconds and the proxy startup timeout defaults to 30 seconds.

Units listed in `endpoints.<name>.readyUnits` are readiness dependencies only: they must not also be included in any enabled instance's `set-cgroup-parent` membership lists. NixOS evaluation checks this globally, after expanding OCI and NixOS container names to their generated systemd service units.

For OCI containers and NixOS containers, list the container names in the corresponding `set-cgroup-parent` field. OCI containers also receive a `--cgroup-parent` option. Set `endpoints.<name>.netns-id` to place that endpoint's activation socket and proxy service in a network namespace. Endpoints sharing a namespace contribute their sockets and proxy services to the same namespace configuration.

Each instance also exposes a `<sliceName>.target`, with `sliceName` defaulting to the instance name. The target starts the units listed in `set-cgroup-parent` and the freeze/thaw unit. Those same member units have `PartOf=<sliceName>.target`, so restarting the target restarts the whole group. The target is not enabled at boot. The freeze/thaw unit uses `Type=oneshot` with `RemainAfterExit=true`, so systemd waits for the thaw command to finish before starting its ordered member units; its stop command freezes the slice after those units stop.

## Lifecycle

1. A client connects to the generated socket, causing systemd to start the proxy service.
2. The service starts the freeze/thaw unit and waits until the configured health check succeeds.
3. `systemd-socket-proxyd` forwards traffic to the origin endpoint.
4. When the proxy exits after the idle timeout, systemd stops the now-unneeded freeze/thaw unit and freezes the workload slice.

Unix-socket readiness checks use `curl --unix-socket`, except paths containing `phpfpm`, which use `cgi-fcgi`. TCP checks use curl. Set a health-check endpoint the proxy can reach from its own network namespace.

Freezing pauses processes; it does not gracefully stop them or close their database connections. Consider application timeouts and connection behavior before placing stateful or non-idempotent workloads in a sleep-on-idle slice. See the [services guide](../README.md) and [compose guide](../compose/README.md) for consumers.
