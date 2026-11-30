# nixos-base/services/compose/frappe-v16-compose/

> Lazy mode: update this README only when inconsistencies are discovered, with no active search.

1. `frappe-v16-compose/` runs a complete Frappe and ERPNext v16 bench through Podman.
    1. These notes describe the unbuilt 2026-11-07 snapshot documented in the [root README](../../../../README.md).
        1. The authoring sandbox lacked both Nix and Podman.
    2. The bench and runtime use separate storage mechanisms.
        1. A host `<name>-build.service` builds the bench with the official `frappe/build` image.
        2. `frappe-bench-store.sh` captures the result with `nix store add-path` and protects it with a gcroot symlink.
        3. That gcroot provides the stable bench mount source for runtime containers.
        4. Containers mount the bench with `:O` while sites and logs use persistent bind mounts.
        5. MariaDB runs as a NixOS container and, with both Valkey instances and Gunicorn, communicates through unix sockets.
        6. Only frontend nginx listens on `127.0.0.1:8080` inside the workload namespace.
        7. Caddy or Cloudflared reaches the application through proxy-compose and sleep-on-idle.
    3. Files separate options, orchestration, and lifecycle scripts.
        1. `default.nix` imports `options.nix`, `mariadb.nix`, and `frappe-compose.nix`.
        2. `options.nix` declares the large option tree without implementation configuration.
        3. `mariadb.nix` runs MariaDB through [`services/mariadb.nix`](../../mariadb.nix) instead of an OCI image.
        4. `frappe-compose.nix` creates containers, units, directories, namespaces, and proxy wiring.
        5. `frappe-bench-store.sh` builds, captures, gcroots, and hashes the bench specification.
        6. `bench-init.sh` initializes apps, strips Git metadata and logs, and seeds empty common-site configuration.
        7. `bench-readonly.sh` checks for an existing bench without rebuilding it.
        8. `configurator.sh` writes database sockets, Valkey sockets, Socket.IO settings, maintenance flags, and hostname configuration.
        9. `create-site.sh` waits for prerequisites, creates a site, and writes `.site-created`.
        10. `migrate.sh` waits for the marker, installs missing apps, and migrates the site.
        11. The [unmaintained README](unmaintained/README.md) describes the previous implementation.
    4. Each `myOpt.frappe-v16-compose.<name>` instance exposes deployment options.
        1. `enable` defaults to `true`.
        2. `proxy-compose-id` and `netns-id` default to the instance name.
        3. Read-only `sleep-on-idle-id` derives from proxy-compose.
        4. `sopsFile` defaults to the instance name.
        5. `frappe.readOnlyMode` defaults to `false`.
        6. Frappe storage options include `stateDir`, `sitesPath`, `logsPath`, `benchDir`, and `siteName`.
        7. `frappe.apps.<app>` selects enabled repositories and branches.
        8. `frappe.base.tag` selects `docker.io/frappe/base:<tag>`.
        9. `frappe.build.tag` defaults to the ERPNext branch.
        10. MariaDB configuration arrives through `modules.mariadb`, while `nixos-container.name` selects the container.
        11. Valkey options select images, persistent state, container names, and cache or queue socket folders.
        12. `modules.proxy-compose` and `modules.squid` pass host configuration through.
        13. The Frappe env file must provide `INIT_ADMIN_PASSWORD` and `DB_PASSWORD` under `<name>/frappe_envfile`.
        14. The MariaDB secret contains only the root password.
            1. The container imports it as the credential named by `root-password-credential-name`.
            2. `mariadb-create-root-password` grants `root@localhost` both `unix_socket` and password authentication.
    3. Files separate options, orchestration, module wiring, and lifecycle scripts.
        1. `default.nix` imports `options.nix`, `frappe-compose.nix`, `netns.nix`, `proxy-compose.nix`, and `squid.nix`.
        2. `options.nix` declares the large option tree without implementation configuration.
        3. `frappe-compose.nix` creates containers, units, and directories, and declares assertions and sops secrets.
        4. `netns.nix` attaches the workload containers to the instance network namespace.
        5. `proxy-compose.nix` wires the instance proxy and its sleep-on-idle front door.
        6. `squid.nix` wires the instance Squid egress proxy when `squid.enable` is set.
        7. `frappe-bench-store.sh` builds, captures, gcroots, and hashes the bench specification.
        8. `bench-init.sh` initializes apps, strips Git metadata and logs, and seeds empty common-site configuration.
        9. `bench-readonly.sh` checks for an existing bench without rebuilding it.
        10. `configurator.sh` writes database sockets, Valkey sockets, Socket.IO settings, maintenance flags, and hostname configuration.
        11. `create-site.sh` waits for prerequisites, creates a site, and writes `.site-created`.
        12. `migrate.sh` waits for the marker, installs missing apps, and migrates the site.
        13. The [unmaintained README](unmaintained/README.md) describes the previous implementation.
    4. Each `myOpt.frappe-v16-compose.<name>` instance exposes deployment options.
        1. `enable` defaults to `true`.
        2. `proxy-compose-id` and `netns-id` default to the instance name.
        3. `sleep-on-idle-id` also defaults to the instance name.
        4. `sopsFile` must be set explicitly.
        5. Read-only `containerNames` lists the twelve workload containers for namespace and cgroup wiring.
        6. Read-only `appsJson` stores the generated apps specification consumed by the build unit.
        7. `frappe.readOnlyMode` defaults to `false`.
        8. Frappe storage options include `stateDir`, `sitesPath`, `logsPath`, `benchDir`, and `siteName`.
        9. `frappe.apps.<app>` selects enabled repositories and branches.
        10. `frappe.base.tag` selects `docker.io/frappe/base:<tag>`.
        11. `frappe.build.tag` defaults to the ERPNext branch.
        12. MariaDB options select its image, state directory, and environment-secret key.
        13. Valkey options select images, persistent state, container names, and cache or queue socket folders.
        14. `squid.enable` must be set explicitly, and `modules.proxy-compose` and `modules.squid` pass host configuration through.
        15. The Frappe env file must provide `INIT_ADMIN_PASSWORD` and `DB_PASSWORD` under `<name>/frappe_envfile`.
        16. The MariaDB env file must provide `MARIADB_ROOT_PASSWORD` under `<name>/mariadb_envfile`.
    5. Assertions and dependencies enforce deployment ordering.
        1. An enabled ERPNext declaration requires its branch to match `frappe.build.tag`.
        2. Declaring Helpdesk requires Telephony.
        3. The build unit must complete before the configurator starts.
        4. Valkey precedes configurator, create-site, migrate, backend workers, and frontend through `dependsOn`.
        5. The MariaDB container starts independently, and `create-site.sh` waits for its socket.
        6. Runtime components include backend, websocket, scheduler, two queue workers, and frontend.
    6. Read-only mode is the deployment-safety mechanism.
        1. First deployment requires `readOnlyMode = false` to build, create, install, and migrate.
        2. Read-only mode uses `bench-readonly.sh` and fails if no bench exists.
        3. It sets `READONLY=1` so create-site refuses new site creation.
        4. It skips app synchronization and migration.
        5. It enables `maintenance_mode` and `allow_reads_during_maintenance`.
        6. Set read-only mode after successful deployment to prevent unintended bench and site changes.
        7. Temporarily disable it for deliberate upgrades and restore it afterward.
    7. Tmpfiles ownership is part of the runtime contract.
        1. Frappe sites and logs use mode `0770` with ownership `1000:0`.
        2. The backend socket directory uses mode `0750` with ownership `1000:0`.
        3. The shared MariaDB directory uses mode `0711` with `mysql` ownership, and its data directory uses mode `0700`.
        4. The MariaDB socket lives directly in the shared directory, which Frappe containers mount at `/run/mysqld`.
        5. Valkey state and socket directories use mode `0750` with ownership `999:0`.
        6. Valkey queue state uses mode `0700` with ownership `999:0` and recursive ownership correction.
        7. Incorrect ownership prevents database startup or socket creation.
    8. Store capture and mounts impose operational constraints.
        1. Store insertion and gcroot creation require root or an appropriately trusted Nix user.
        2. The rebuild key hashes the apps specification, branch, and builder tag into a 12-character prefix stored beside the gcroot.
        3. `FORCE=1` bypasses the unchanged-specification skip.
        4. Environment and resource-limit changes do not automatically rebuild the bench.
        5. The configurator regenerates `sites/apps.txt` from installed app directories.
        6. Assets mount read-only and noexec under `sites/assets`, so preserve mount ordering relative to the bench overlay.
        7. Keep host socket paths, container socket paths, and socket environment variables synchronized.
        8. MariaDB sets `skip-networking` and its socket through `services.mysql.settings.mysqld` in a private-network container, while Valkey instances use `--port 0` and unix sockets.
        9. The cache Valkey disables snapshots, while the queue Valkey keeps persistent state.
        10. `MARIADB_SERVICE = "localhost"` satisfies application configuration without enabling database TCP.
        11. Frontend health checks use `/api/method/ping` on namespace-local `127.0.0.1:8080`.
        12. Namespace wiring requires a sleep-on-idle instance with `endpoints.default`.
        13. Containers default to `autoStart = false`.
        14. Hostname changes require rerunning the configurator because `HOST_NAME` embeds `https://<hostname>`.
    9. Container hardening stays deliberately low-risk.
        1. Every runtime container sets `--security-opt=no-new-privileges`, which blocks setuid or file-capability escalation.
        2. Valkey and Frappe keep `--umask=0007`, while MariaDB keeps `--umask=0027`.
        3. Per-tier `--pids-limit` values (`256` for Valkey, `512` for MariaDB and Frappe) cap fork bombs.
        4. MariaDB, Valkey, and Frappe keep fixed non-root users, and Frappe keeps `--group-add=0`.
        5. The build unit sets `LimitCORE = 0`, matching the repository-wide coredump policy.
        6. High-risk flags stay out of this module: capability drops, read-only roots, private IPC/PID/UTS/cgroup namespaces, and `NoNewPrivileges` on the build unit.
        7. Removing the build unit's `NoNewPrivileges` keeps rootless Podman able to start `newuidmap` helpers.
        8. Filesystem mount flags such as `noexec`, `nosuid`, and `nodev` remain in the per-role bind mounts rather than in `extraOptions`.
    10. Upgrade the stack deliberately.
        1. Select compatible base-image tags, builder tags, and app branches while satisfying the ERPNext assertion.
        2. Update `pkgs.mariadb` and the Valkey images from the [shared package scope](../../../common/myPkgs.nix).
        3. Replace `mariadb.image`, `mariadb.stateDir`, `mariadb.envFile-key`, and `mariadb.containerName` with `modules.mariadb` and `nixos-container.name`.
        4. Disable read-only mode and watch build, configurator, create-site, and migrate complete.
        5. Re-enable read-only mode after verification.
        6. Read create-site's recovery guidance before touching partial-site markers or using destructive `bench drop-site` commands.
    10. Read the related READMEs for shared infrastructure.
        2. Update MariaDB and Valkey images from the [shared package scope](../../../common/myPkgs.nix).
        3. Disable read-only mode and watch build, configurator, create-site, and migrate complete.
        4. Re-enable read-only mode after verification.
        5. Read create-site's recovery guidance before touching partial-site markers or using destructive `bench drop-site` commands.
    11. Read the related READMEs for shared infrastructure.
        1. The [compose README](../README.md) compares container runtimes and persistence.
        2. The [sleep-on-idle README](../../sleep-on-idle/README.md) describes the freeze and thaw front door.
        3. The [services README](../../README.md) describes namespaces and Squid egress.
        4. The [previous-generation README](unmaintained/README.md) explains historical design differences.
