# Frappe v16 composition

This active composition deploys a Frappe/ERPNext v16 bench using Podman containers plus a NixOS container for supporting services. Its Nix modules and scripts split option declarations, bench creation, application containers, database and Valkey wiring, network setup, proxy publishing, and optional Squid egress.

## Configure an instance

Declare an instance under `myOpt.frappe-v16-compose.<name>`. Read `options.nix` for the complete option tree and required values. In particular, provide the host storage paths, site name, base and build tags, app branches, SOPS file, and the MariaDB/Valkey settings. `frappe.base.tag`, `frappe.branch`, and `frappe.build.tag` must all be explicit `v16.x.y` tags and must match; none has a default. `frappe.branch` supplies the Framework ref to `bench init`. Their relationship follows the upstream image definitions in https://raw.githubusercontent.com/frappe/frappe_docker/main/docker-bake.hcl. When enabled, the `erpnext`, `hrms`, `crm`, and `helpdesk` app branches must each be pinned to a `v16.x.y` tag, independently of the Frappe image tag. Do not include `frappe` in `frappe.apps`, because the framework is installed separately by `bench init`. Helpdesk requires Telephony.

The Frappe environment secret must provide `INIT_ADMIN_PASSWORD` and `DB_PASSWORD`. The MariaDB root credential is configured separately through the MariaDB service options. Keep secret values in the SOPS-encrypted file, not in Nix source.

The composition creates the Frappe frontend, backend, websocket, scheduler, queue workers, configurator, site-creation, and migration containers. Database and Valkey services run inside the associated NixOS container and communicate with Frappe over Unix sockets. Host state directories preserve site data and logs outside the container's ephemeral root. The frontend is reached through the shared proxy and sleep-on-idle modules; configure the proxy hostname and required service options in the instance.

Single-use volume, health-check, and service values are inlined; mounted shell and Python scripts reference source paths inline for copying into the Nix store and are invoked through Bash or Python; executable wrappers remain where commands run directly on the host.

## Bench transfer helper

When at least one Frappe v16 instance is enabled, the host installs the shared `my-frappe-helper` command. Both the bench root and its hash marker are explicit per-instance settings with no defaults: `frappe.benchDir` and `frappe.bench-hash-path`. Both paths must resolve below `/var/lib`.

`copy-bench` transfers the complete Nix store closure and its matching hash marker:

```sh
my-frappe-helper copy-bench \
  --target-host admin@target-host \
  --host-bench-dir /var/lib/frappe-bench \
  --host-bench-hash-path /var/lib/frappe-bench.hash \
  --target-bench-dir /var/lib/frappe-bench \
  --target-bench-hash-path /var/lib/frappe-bench.hash
```

Run `copy-bench` with `sudo` on the source host. The helper performs local path inspection, permission repair, and Nix closure export as root, but runs SSH as the invoking account (`SUDO_UID`) so that account's SSH configuration, keys, and agent are used. The target also requires `sudo`: the SSH command invokes the fixed `receive-bench` operation with `sudo -n`, and the target sudoers rule below must authorize it. Reports list each directory component's owner, mode, and world-search status, as well as every created directory and permission change. For safety, existing ancestors must be root-owned and not group- or other-writable; the helper will report and stop on an unsafe ancestor rather than taking ownership or loosening its write permissions. It only adds `o+x` when a root-owned, non-writable directory needs public traversal for the hash file.

The target SSH account needs a narrowly scoped passwordless sudo rule for the fixed `receive-bench` operation. Do not grant general passwordless sudo. The target host generates an allowlist from its enabled Frappe instances, and the receiver accepts only an exact configured `benchDir`/`bench-hash-path` pair. It imports the incoming Nix export stream as root, registers that GC root, and writes the hash marker. It can create parent directories and add only the required world-search (`o+x`) permission to hash-path ancestors, with before/after reports. Hash files are written as `0644`. This does not add the account to `nix.settings.trusted-users`.

Add this to the target host and replace `YOUR_SSH_USER`:

```nix
security.sudo.extraRules = [{
  users = [ "YOUR_SSH_USER" ];
  commands = [{
    command = "/run/current-system/sw/bin/my-frappe-helper receive-bench *";
    options = [ "NOPASSWD" ];
  }];
}];
```

The source exports the full requisites closure with `nix-store --query --requisites` and streams it over SSH to the fixed root-side receiver. This avoids requiring the target Nix daemon to accept unsigned imports from an untrusted user. The receiver validates that all configured paths resolve below `/var/lib`, reports ownership and modes, imports the closure, registers the GC root, and writes the hash marker. Set the target instance's `frappe.benchDir` and `frappe.bench-hash-path` to exactly match the two target arguments.

The operation copies only the bench store closure and its hash marker. It does not copy `sites`, logs, database contents, secrets, or runtime configuration.

## First deployment and upgrades

`frappe.readOnlyMode` defaults to `false`. Leave it disabled for an initial deployment so the bench can be built and the site can be created and migrated. The bench builder stores the generated bench and uses a GC root so runtime containers can mount a stable path. That path is a Nix store path, so the containers see it as read-only even though it is mounted as an overlay; the module backs `<bench>/config` with a tmpfs because Frappe keeps its bench-global file locks there, and the containers otherwise fail with `Permission denied` on `config/site_config.lock`.

After a successful deployment, `readOnlyMode = true` makes the module use the existing bench, prevents automatic site creation, and skips app synchronization and migrations. Disable read-only mode deliberately for an upgrade, monitor the build and migration units, then restore it after verification. Read the scripts before manually removing site markers or database data.

With `debug-log-file` set, a failed bench build replaces that host file with HTTPS connectivity diagnostics for `pypi.org/simple/pip/` and `files.pythonhosted.org`, comparing default Podman networking with host networking. Each diagnostic container is limited to 45 seconds; diagnostics preserve the original build exit status and do not change build networking. Successful builds do not write diagnostics. Site-creation diagnostics use the same file and can replace a previous bench report; successful site creation leaves its contents unchanged. With `debug-log-file = null`, no bench diagnostic containers run.

## Readiness and the container runner

Site creation and writable migrations use bounded, active readiness probes: site creation authenticates to MariaDB and pings both Valkey instances, while migration queries the site database through Frappe and pings both Valkey instances. Runtime health checks exercise the backend socket, database and Valkey connections, worker Valkey access, Socket.IO, and the frontend HTTP endpoint. Before any Frappe OCI container starts, its systemd unit requires and is ordered after the read-only `myOpt.squid.<name>.health-check.serviceName` unit exported by `services/squid.nix`; Frappe does not define or name that unit itself. Squid places the readiness unit in its configured network namespace and sleep-on-idle slice. The unit uses `Type=notify` and `RemainAfterExit=true`: its generated `health-check.command` probes every configured `egress-restriction.fqdns` value with HTTPS through Squid, retrying proxy, DNS, TCP, and TLS failures until all FQDNs are reachable or `health-check.timeout` seconds elapse. The timeout defaults to 600 seconds. Individual curl attempts are bounded; after all probes pass the command sends `READY=1` and exits, leaving the unit active. Bash owns the retry deadline, while `TimeoutStartSec` is set 15 seconds beyond it as a finite systemd guard. The bench-build service remains independent because it runs outside the Frappe network namespace. The public website's sleep-on-idle proxy separately waits for the Frappe `/api/method/ping` endpoint before it starts forwarding. The migration probe and the backend health check change into the bench's `sites` directory before initializing Frappe, because Frappe's file logging resolves `../logs` and `<site>/logs` relative to the working directory; the `bench` CLI relies on the same convention. Every script container signals completion with a marker in the sites directory: the configurator writes `.configured`, site creation writes `<site>/.site-created`, and migration writes `<site>/.site-migrated`. Each marker is removed by the `ExecStartPre` of the unit that produces it, so a marker left behind by an earlier boot cannot be mistaken for a finished step. Site creation waits up to ten minutes for `.configured` and its unit start is capped at thirty minutes, which leaves room for a first image pull; runtime services wait for `.site-migrated` in writable mode or `.site-created` in read-only mode.

Site creation leaves the site's database name, user, and password to Frappe, which stores them in `sites/<site>/site_config.json` and creates the account with Frappe's default login scope, the connecting host `localhost`; MariaDB is reachable only through the Unix socket, so a `%` scope is not needed. With `debug-log-file` set to a host path, when `bench new-site` fails and whenever `sites/<site>` exists without `.site-created`, the create-site container runs `diagnose-create-site.py` and writes its output to that file, replacing the previous run's; it connects as the MariaDB root over the socket and reports the server version, the state of the authentication plugins and `old_passwords`, the `mysql.global_priv` rows of the site's database user with the stored hash length and whether the hash matches the recorded or the root password, logins of temporary probe accounts with 12- and 16-character passwords that it creates and drops again, and finally a login of the site user with the recorded password. No password is printed. Its output names the statements that either align the account with `site_config.json` or drop it together with the database, so the half-created site can be repaired or recreated before the unit restarts.

`valkey.cache.serverName` and `valkey.queue.serverName` configure the NixOS Redis/Valkey instance names. They default to `cache` and `queue` and must remain distinct. The derived in-container mount paths are exposed as read-only `valkey.cache.socketDir`, `valkey.queue.socketDir`, and `valkey.queue.dataDir` options. When Helpdesk is enabled, its branch must be a `v16.x.y` version tag. Helpdesk uses Redis Search on the cache instance: Redis 8 or newer provides it built in; when the cache server is Valkey, configure `valkey-search.package` with a Valkey Search module package; `pkgs.myPkgs.valkey-search-v1_3` is provided as an example. The selected package must expose `minimumValkeyVersion`; the module asserts that the Valkey server package meets that requirement. The Valkey Search 1.3.0 package requires Valkey 9.1.0 or newer. No Search toggle or manually supplied module path is needed.

`frappe.runner` names a command that is installed in the system profile and runs work inside the running backend container, which has the bench, the writable sites directory, the database socket, and the Valkey sockets. It defaults to `frappe-<instance>` and always takes the form `<runner> run -- <command>`, so `frappe-erpnext run -- bench --site erp.example.com list-apps` runs the `bench` CLI as the container's `frappe` user, and `frappe-erpnext run -- ./install-app.sh erpnext` copies the host file into the container, executes it there with its arguments, and removes it afterwards. Scripts run with their shebang, and a script without one runs as a shell script. The command propagates the exit status, refuses to start when the backend container is stopped, and prints usage instead of touching the container when `run --` is missing. Login methods, app installations, and one-off `bench` operations belong here rather than in the module, so the migration step only synchronizes apps and runs `bench migrate`.

Containers run as `frappe` (uid 1000) with `--cap-drop=ALL`, `--security-opt=no-new-privileges`, and `--pids-limit=2048`; none of these constrain the workload, because the user is unprivileged and every listener is above port 1024. The `config` tmpfs is writable through group 0, so it depends on `--group-add=0`; keep that option if you change the ownership of the bench or the state directories. The bench builder keeps `--security-opt=no-new-privileges` and `--pids-limit=2048` but not `--cap-drop=ALL`, because it runs as root whenever the build unit runs as root.

The state directories, container names, socket paths, and secret keys are part of the deployment contract. Coordinate changes to them across the NixOS container, Podman containers, proxy, and SOPS configuration. The previous standalone bench builder is parked in [`unmaintained/`](unmaintained/README.md).

See the [compose overview](../README.md) for shared conventions, the [services guide](../../README.md) for network and egress primitives, and the [sleep-on-idle guide](../../sleep-on-idle/README.md) for socket activation and cgroup freezing.
