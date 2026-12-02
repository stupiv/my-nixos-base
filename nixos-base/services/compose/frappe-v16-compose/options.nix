{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
in {
  options.myOpt.frappe-v16-compose = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          example = true;
          description = "Enable this Frappe v16 instance; disabling it removes its containers, units, secrets, and directory rules.";
        };
        workaround.no-squid = mkOption {
          type = types.bool;
          example = true;
          description = "Skip the Squid egress namespace for this instance.";
        };
        debug-log-file = mkOption {
          type = types.nullOr (types.strMatching "^/.+[^/]$");
          default = null;
          example = "/var/log/${name}-debug.log";
          description = "Host file the create-site container appends the site database diagnostics to when site creation fails; null disables them.";
        };
        modules = {
          proxy-compose = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the proxy-compose instance that publishes this deployment.";
            example = {hostname = "erp.example.com";};
          };
          squid = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the Squid instance that provides egress for this deployment.";
            example = {};
          };
          netns = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the network namespace instance that carries the containers.";
            example = {};
          };
          mariadb = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the MariaDB instance that serves this deployment.";
            example = {};
          };
          valkey = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the Valkey instance that serves this deployment.";
            example = {};
          };
        };
        proxy-compose-id = mkOption {
          type = types.anything;
          default = name;
          description = "Name of the proxy-compose instance that publishes this deployment.";
          example = "erpnext";
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Name of the sleep-on-idle instance that freezes this deployment when it is idle.";
          example = "erpnext";
        };
        netns-id = mkOption {
          type = types.anything;
          default = name;
          description = "Name of the network namespace instance that carries this deployment's containers.";
          example = "erpnext";
        };
        sopsFile = mkOption {
          type = types.anything;
          description = "SOPS file that provides the Frappe environment secret.";
          example = "/etc/nixos/secrets/frappe.yaml";
        };
        appsJson = mkOption {
          type = types.singleLineStr;
          default = let
            apps = filterAttrs (_: app: app.enable) cfg.frappe.apps;
            appsList = mapAttrsToList (_: app: {inherit (app) url branch;}) apps;
          in
            toString (pkgs.writeText "apps-${name}.json" (builtins.toJSON appsList));
          readOnly = true;
          description = "Generated apps.json that lists the enabled apps for the bench builder.";
        };
        oci-containers = mkOption {
          type = types.listOf types.singleLineStr;
          default = with cfg; [
            frappe.frontend.containerName
            frappe.configurator.containerName
            frappe.create-site.containerName
            frappe.migrate.containerName
            frappe.queue-long.containerName
            frappe.queue-short.containerName
            frappe.scheduler.containerName
            frappe.backend.containerName
            frappe.websocket.containerName
          ];
          readOnly = true;
          description = "Container names owned by this instance, used by sleep-on-idle to freeze and resume them.";
        };
        frappe = {
          readOnlyMode = mkOption {
            type = types.bool;
            default = false;
            description = "Serve the existing bench and site without building the bench or creating and migrating the site.";
            example = true;
          };
          enableEmailLinkLogin = mkOption {
            type = types.bool;
            default = true;
            description = "Enable Frappe's email link login option; applied during writable migrations.";
            example = false;
          };
          enablePasswordLogin = mkOption {
            type = types.bool;
            default = true;
            description = "Enable username and password login; applied during writable migrations.";
            example = false;
          };
          stateDir = mkOption {
            type = types.strMatching "^/var/lib/.+[^/]$";
            example = "/var/lib/${name}/frappe";
            description = "Host directory that holds persistent Frappe state; sitesDir and logsDir are derived from it.";
          };
          sitesPath = mkOption {
            type = types.strMatching "^/.+[^/]$";
            example = "/sites";
            description = "Path appended to stateDir for site data.";
          };
          logsPath = mkOption {
            type = types.strMatching "^/.+[^/]$";
            example = "/logs";
            description = "Path appended to stateDir for bench logs.";
          };
          sitesDir = mkOption {
            type = types.singleLineStr;
            default = "${cfg.frappe.stateDir}${cfg.frappe.sitesPath}";
            readOnly = true;
            description = "Resolved host path of the sites directory.";
          };
          logsDir = mkOption {
            type = types.singleLineStr;
            default = "${cfg.frappe.stateDir}${cfg.frappe.logsPath}";
            readOnly = true;
            description = "Resolved host path of the logs directory.";
          };
          benchDir = mkOption {
            type = types.singleLineStr;
            description = "Host path of the gcroot symlink that the bench builder publishes and the containers mount as the bench.";
            example = "/var/lib/frappe-bench";
          };
          apps = mkOption {
            type = types.attrsOf (types.submodule ({name, ...}: {
              options = {
                enable = mkOption {
                  type = types.bool;
                  default = true;
                  description = "Install this app in the bench.";
                  example = false;
                };
                version = mkOption {
                  type = types.nullOr (types.strMatching "^v?[0-9]+\\.[0-9]+\\.[0-9]+$");
                  default = null;
                  description = "Semantic version of this app when its branch is not a version tag.";
                  example = "16.2.2";
                };
                url = mkOption {
                  type = types.singleLineStr;
                  default = "https://github.com/frappe/${name}";
                  description = "Git URL that the bench builder clones.";
                  example = "https://github.com/frappe/erpnext";
                };
                branch = mkOption {
                  type = types.singleLineStr;
                  description = "Git branch or tag to build for this app.";
                  example = "version-16";
                };
              };
            }));
            description = "Applications installed in the bench, keyed by app name.";
          };
          branch = mkOption {
            type = types.singleLineStr;
            default = cfg.frappe.base.tag;
            readOnly = true;
            description = "Frappe framework branch, fixed by the base image tag. See https://raw.githubusercontent.com/frappe/frappe_docker/main/docker-bake.hcl";
            example = "version-16";
          };
          base = {
            tag = mkOption {
              type = types.strMatching "^v16\.[0-9]+\.[0-9]+$";
              description = "Frappe base image tag, for example v16.26.2; the framework branch follows it.";
              example = "v16.26.2";
            };
            image = mkOption {
              type = types.singleLineStr;
              default = "docker.io/frappe/base:${cfg.frappe.base.tag}";
              readOnly = true;
              description = "Image reference derived from the base tag.";
            };
          };
          build = {
            serviceName = mkOption {
              type = types.singleLineStr;
              default = "${name}-build";
              description = "Systemd unit that builds the bench and publishes it to the Nix store.";
              example = "erpnext-build";
            };
            tag = mkOption {
              type = types.strMatching "^v16\.[0-9]+\.[0-9]+$";
              default = cfg.frappe.apps.erpnext.branch;
              description = "Tag of the frappe/build image; it must equal the ERPNext branch when ERPNext is enabled. See https://raw.githubusercontent.com/frappe/frappe_docker/main/docker-bake.hcl";
              example = "v16.26.2";
            };
          };
          frontend.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-frontend";
            description = "Name of the frontend container and its unit.";
            example = "erpnext-frontend";
          };
          backend = {
            containerName = mkOption {
              type = types.singleLineStr;
              default = "${name}-backend";
              description = "Name of the backend container and its unit.";
              example = "erpnext-backend";
            };
            socket-folder = mkOption {
              type = types.singleLineStr;
              default = "/run/${name}/backend";
              readOnly = true;
              description = "Host directory where the backend publishes its gunicorn socket.";
            };
          };
          configurator.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-configurator";
            description = "Name of the configurator container and its unit.";
            example = "erpnext-configurator";
          };
          siteName = mkOption {
            type = types.singleLineStr;
            description = "Frappe site name that this instance creates and the frontend serves.";
            example = "erp.example.com";
          };
          create-site.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-create-site";
            description = "Name of the site-creation container and its unit.";
            example = "erpnext-create-site";
          };
          migrate.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-migrate";
            description = "Name of the migration container and its unit.";
            example = "erpnext-migrate";
          };
          queue-long.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-queue-long";
            description = "Name of the long queue worker container and its unit.";
            example = "erpnext-queue-long";
          };
          queue-short.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-queue-short";
            description = "Name of the short queue worker container and its unit.";
            example = "erpnext-queue-short";
          };
          scheduler.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-scheduler";
            description = "Name of the scheduler container and its unit.";
            example = "erpnext-scheduler";
          };
          websocket.containerName = mkOption {
            type = types.singleLineStr;
            default = "${name}-websocket";
            description = "Name of the Socket.IO container and its unit.";
            example = "erpnext-websocket";
          };
          envFile-key = mkOption {
            type = types.singleLineStr;
            description = "SOPS secret attribute that holds the Frappe environment file; the file must define INIT_ADMIN_PASSWORD and DB_PASSWORD.";
            example = "frappe-env";
          };
        };
        nixos-container = {
          name = mkOption {
            type = types.singleLineStr;
            default = name;
            description = "Name of the NixOS container that runs MariaDB and Valkey for this instance.";
            example = "erpnext";
          };
        };
        mariadb-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.mariadb.${cfg.nixos-container.name};
          readOnly = true;
          description = "MariaDB options of the NixOS container, read from myOpt.mariadb.";
        };
        valkey = {
          cache = {
            serverName = mkOption {
              type = types.strMatching "^[a-zA-Z0-9][a-zA-Z0-9_-]*$";
              default = "cache";
              description = "Name of the NixOS Redis server used for the Valkey cache.";
              example = "cache";
            };
            socket-path = mkOption {
              type = types.strMatching "^/run/.+/[^/]+\.sock$";
              default = "/run/${cfg.nixos-container.name}/valkey-cache/valkey-cache.sock";
              description = "Host path of the Valkey cache socket shared with the containers.";
              example = "/run/erpnext/valkey-cache/valkey-cache.sock";
            };
            search = {
              module = mkOption {
                type = types.nullOr (types.strMatching "^/.+\\.so$");
                default = null;
                description = "Path to the Valkey Search module loaded by the cache server.";
                example = "/nix/store/...-valkey-search/lib/libsearch.so";
              };
              version = mkOption {
                type = types.nullOr (types.strMatching "^v?[0-9]+\\.[0-9]+\\.[0-9]+$");
                default = null;
                description = "Version of the configured Valkey Search module; it must match the module binary and be compatible with the Valkey server version.";
                example = "1.3.0";
              };
            };
          };
          queue = {
            serverName = mkOption {
              type = types.strMatching "^[a-zA-Z0-9][a-zA-Z0-9_-]*$";
              default = "queue";
              description = "Name of the NixOS Redis server used for the Valkey queue.";
              example = "queue";
            };
            stateDir = mkOption {
              type = types.singleLineStr;
              description = "Host directory that keeps the Valkey queue data.";
              example = "/var/lib/valkey-queue";
            };
            socket-path = mkOption {
              type = types.strMatching "^/run/.+/[^/]+\.sock$";
              default = "/run/${cfg.nixos-container.name}/valkey-queue/valkey-queue.sock";
              description = "Host path of the Valkey queue socket shared with the containers.";
              example = "/run/erpnext/valkey-queue/valkey-queue.sock";
            };
          };
        };
      };
    }));
  };
}
