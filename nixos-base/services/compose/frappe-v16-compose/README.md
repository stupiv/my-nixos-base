# Frappe v16 composition

This active composition deploys a Frappe/ERPNext v16 bench using Podman containers plus a NixOS container for supporting services. Its Nix modules and scripts split option declarations, bench creation, application containers, database and Valkey wiring, network setup, proxy publishing, and optional Squid egress.

## Configure an instance

Declare an instance under `myOpt.frappe-v16-compose.<name>`. Read `options.nix` for the complete option tree and required values. In particular, provide the host storage paths, site name, base and build tags, app branches, SOPS file, and the MariaDB/Valkey settings. The `apps.erpnext.branch` and build tag must agree when ERPNext is enabled; Helpdesk requires Telephony.

The Frappe environment secret must provide `INIT_ADMIN_PASSWORD` and `DB_PASSWORD`. The MariaDB root credential is configured separately through the MariaDB service options. Keep secret values in the SOPS-encrypted file, not in Nix source.

The composition creates the Frappe frontend, backend, websocket, scheduler, queue workers, configurator, site-creation, and migration containers. Database and Valkey services run inside the associated NixOS container and communicate with Frappe over Unix sockets. Host state directories preserve site data and logs outside the container's ephemeral root. The frontend is reached through the shared proxy and sleep-on-idle modules; configure the proxy hostname and required service options in the instance.

## First deployment and upgrades

`frappe.readOnlyMode` defaults to `false`. Leave it disabled for an initial deployment so the bench can be built and the site can be created and migrated. The bench builder stores the generated bench and uses a GC root so runtime containers can mount a stable path. That path is a Nix store path, so the containers see it as read-only even though it is mounted as an overlay; the module backs `<bench>/config` with a tmpfs because Frappe keeps its bench-global file locks there, and the containers otherwise fail with `Permission denied` on `config/site_config.lock`.

After a successful deployment, `readOnlyMode = true` makes the module use the existing bench, prevents automatic site creation, and skips app synchronization and migrations. Disable read-only mode deliberately for an upgrade, monitor the build and migration units, then restore it after verification. Read the scripts before manually removing site markers or database data.

## Readiness and login settings

Site creation and writable migrations use bounded, active readiness probes: site creation authenticates to MariaDB and pings both Valkey instances, while migration queries the site database through Frappe and pings both Valkey instances. Runtime health checks exercise the backend socket, database and Valkey connections, worker Valkey access, Socket.IO, and the frontend HTTP endpoint. Every script container signals completion with a marker in the sites directory: the configurator writes `.configured`, site creation writes `<site>/.site-created`, and migration writes `<site>/.site-migrated`. Each marker is removed by the `ExecStartPre` of the unit that produces it, so a marker left behind by an earlier boot cannot be mistaken for a finished step. Site creation waits up to ten minutes for `.configured` and its unit start is capped at thirty minutes, which leaves room for a first image pull; runtime services wait for `.site-migrated` in writable mode or `.site-created` in read-only mode.

Site creation leaves the site's database name, user, and password to Frappe, which stores them in `sites/<site>/site_config.json` and creates the account with Frappe's default login scope, the connecting host `localhost`; MariaDB is reachable only through the Unix socket, so a `%` scope is not needed. With `debug-log-file` set to a host path, when `bench new-site` fails and whenever `sites/<site>` exists without `.site-created`, the create-site container runs `diagnose-create-site.py` and writes its output to that file, replacing the previous run's; it connects as the MariaDB root over the socket and reports the server version, the state of the authentication plugins and `old_passwords`, the `mysql.global_priv` rows of the site's database user with the stored hash length and whether the hash matches the recorded or the root password, logins of temporary probe accounts with 12- and 16-character passwords that it creates and drops again, and finally a login of the site user with the recorded password. No password is printed. Its output names the statements that either align the account with `site_config.json` or drop it together with the database, so the half-created site can be repaired or recreated before the unit restarts.

`valkey.cache.serverName` and `valkey.queue.serverName` configure the NixOS Redis/Valkey instance names. They default to `cache` and `queue` and must remain distinct.

`frappe.enableEmailLinkLogin` and `frappe.enablePasswordLogin` both default to `true`; writable migrations apply them to Frappe's System Settings. When password login is disabled, Frappe requires another login method: email-link login, social login, or LDAP. Email-link login is enabled by default, but can be disabled when another supported method is configured. Read-only mode skips applying these settings.

Containers run as `frappe` (uid 1000) with `--cap-drop=ALL`, `--security-opt=no-new-privileges`, and `--pids-limit=2048`; none of these constrain the workload, because the user is unprivileged and every listener is above port 1024. The `config` tmpfs is writable through group 0, so it depends on `--group-add=0`; keep that option if you change the ownership of the bench or the state directories. The bench builder keeps `--security-opt=no-new-privileges` and `--pids-limit=2048` but not `--cap-drop=ALL`, because it runs as root whenever the build unit runs as root.

The state directories, container names, socket paths, and secret keys are part of the deployment contract. Coordinate changes to them across the NixOS container, Podman containers, proxy, and SOPS configuration. The previous standalone bench builder is parked in [`unmaintained/`](unmaintained/README.md).

See the [compose overview](../README.md) for shared conventions, the [services guide](../../README.md) for network and egress primitives, and the [sleep-on-idle guide](../../sleep-on-idle/README.md) for socket activation and cgroup freezing.
