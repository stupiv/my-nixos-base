{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;

  in-container-bench-dir = "/home/frappe/frappe-bench";
  assets-path = "/sites/assets";
  in-container-frappe-socket-folder = "/run/frappe";
  in-container-mariadb-socket-folder = "/run/mysqld";
  in-container-valkey-cache-socket-folder = "/run/valkey-cache";
  in-container-valkey-queue-socket-folder = "/run/valkey-queue";
  socketio_port = "9000";
  in-container-sites-dir = "${in-container-bench-dir}/sites";
  frappe-socket = "${in-container-frappe-socket-folder}/gunicorn.sock";

  health-check-options = command: [
    "--health-cmd=${command}"
    "--health-interval=10s"
    "--health-timeout=15s"
    "--health-start-period=60s"
    "--health-retries=6"
  ];

  configured-marker-path = cfg: "${cfg.frappe.sitesDir}/.configured";
  created-marker-path = cfg: "${cfg.frappe.sitesDir}/${cfg.frappe.siteName}/.site-created";
  migrated-marker-path = cfg: "${cfg.frappe.sitesDir}/${cfg.frappe.siteName}/.site-migrated";
  site-ready-marker-path = cfg:
    if cfg.frappe.readOnlyMode
    then created-marker-path cfg
    else migrated-marker-path cfg;

  wait-for-marker = id: marker-path: attempts: pkgs.writeShellScript "frappe-wait-${id}" ''
    set -euo pipefail
    marker=${escapeShellArg marker-path}
    for ((attempt = 0; attempt < ${toString attempts}; attempt++)); do
      if [ -f "$marker" ]; then
        exit 0
      fi
      sleep 1
    done
    echo "Timed out waiting for $marker" >&2
    exit 1
  '';

  clear-marker = id: marker-path: pkgs.writeShellScript "frappe-clear-${id}" ''
    ${pkgs.coreutils}/bin/rm -f -- ${escapeShellArg marker-path}
  '';

  prepare-debug-log-file = file: pkgs.writeShellScript "frappe-prepare-debug-log-file" ''
    ${pkgs.coreutils}/bin/mkdir -p -m 0755 -- ${escapeShellArg (dirOf file)}
    ${pkgs.coreutils}/bin/touch -- ${escapeShellArg file}
    ${pkgs.coreutils}/bin/chmod 0640 -- ${escapeShellArg file}
    ${pkgs.coreutils}/bin/chown 1000:0 -- ${escapeShellArg file}
  '';

  migrate-fingerprint = cfg: builtins.hashString "sha256" (builtins.toJSON {
    appsJson = cfg.appsJson;
    siteName = cfg.frappe.siteName;
    readOnlyMode = cfg.frappe.readOnlyMode;
    migrate = builtins.readFile ./migrate.sh;
    checkMigrateDependencies = builtins.readFile ./check-migrate-dependencies.py;
    features = "${./features}";
    crmNoteColumnEnabled = cfg.features.crm-note-column or false;
    crmNoteColumnFieldname = cfg.crm-note-column-fieldname;
    crmNoteColumnLabel = cfg.crm-note-column-label;
  });

  migrate-fingerprint-path = cfg: "${cfg.frappe.sitesDir}/.migrate-fingerprint";
  migrate-skip-path = cfg: "${cfg.frappe.sitesDir}/.migrate-skip";

  gate-migrate = name: cfg: pkgs.writeShellScript "frappe-gate-migrate-${name}" ''
    set -euo pipefail
    marker=${escapeShellArg (migrated-marker-path cfg)}
    fingerprint_file=${escapeShellArg (migrate-fingerprint-path cfg)}
    skip_file=${escapeShellArg (migrate-skip-path cfg)}
    bench_hash="$(${pkgs.coreutils}/bin/cat ${escapeShellArg cfg.frappe.bench-hash-path} 2>/dev/null || true)"
    expected="$bench_hash:${migrate-fingerprint cfg}"
    if [ ${if cfg.frappe.readOnlyMode then "1" else "0"} = "1" ] || [ -z "$bench_hash" ]; then
      ${pkgs.coreutils}/bin/rm -f -- "$marker" "$fingerprint_file" "$skip_file"
      exit 0
    fi
    if [ -f "$marker" ] && [ -f "$fingerprint_file" ] && [ "$(${pkgs.coreutils}/bin/cat "$fingerprint_file")" = "$expected" ]; then
      ${pkgs.coreutils}/bin/touch -- "$skip_file"
      exit 0
    fi
    ${pkgs.coreutils}/bin/rm -f -- "$marker" "$fingerprint_file" "$skip_file"
  '';

  record-migrate-fingerprint = name: cfg: pkgs.writeShellScript "frappe-record-migrate-fingerprint-${name}" ''
    set -euo pipefail
    marker=${escapeShellArg (migrated-marker-path cfg)}
    fingerprint_file=${escapeShellArg (migrate-fingerprint-path cfg)}
    skip_file=${escapeShellArg (migrate-skip-path cfg)}
    bench_hash="$(${pkgs.coreutils}/bin/cat ${escapeShellArg cfg.frappe.bench-hash-path} 2>/dev/null || true)"
    if [ -f "$skip_file" ]; then
      ${pkgs.coreutils}/bin/rm -f -- "$skip_file"
      exit 0
    fi
    if [ -n "$bench_hash" ] && [ -f "$marker" ]; then
      printf '%s\n' "$bench_hash:${migrate-fingerprint cfg}" > "$fingerprint_file"
    fi
  '';

  frappe-bench-store = getExe (pkgs.writeShellApplication {
    name = "frappe-bench-store";
    runtimeInputs = with pkgs; [podman nix coreutils gnugrep gnused];
    text = builtins.readFile ./frappe-bench-store.sh;
  });
in {
  config = mkIf (instances != {}) {
    assertions = concatLists (mapAttrsToList (name: cfg:
      let
        has-enabled-app = app:
          builtins.hasAttr app cfg.frappe.apps && cfg.frappe.apps.${app}.enable;
        is-v16-tag = tag: builtins.match "^v16\\.[0-9]+\\.[0-9]+$" tag != null;
      in [
        {
          assertion = cfg.frappe.bench-hash-path != cfg.frappe.benchDir
            && !(hasPrefix "${cfg.frappe.benchDir}/" cfg.frappe.bench-hash-path);
          message = "frappe.bench-hash-path must be outside the read-only frappe.benchDir store tree.";
        }
        {
          assertion = cfg.frappe.base.tag == cfg.frappe.branch && cfg.frappe.branch == cfg.frappe.build.tag;
          message = "Frappe base image tag, framework ref, and build image tag must match. See https://raw.githubusercontent.com/frappe/frappe_docker/main/docker-bake.hcl";
        }
        {
          assertion = !(builtins.hasAttr "frappe" cfg.frappe.apps);
          message = "Do not include frappe in frappe.apps; the framework is installed separately.";
        }
        {
          assertion = !(has-enabled-app "helpdesk") || has-enabled-app "telephony";
          message = "Helpdesk requires the Telephony app to be instances. See https://github.com/frappe/helpdesk";
        }
        {
          assertion = cfg.valkey.cache.serverName != cfg.valkey.queue.serverName;
          message = "Valkey cache and queue server names must be different.";
        }
        {
          assertion = outerCfg.myOpt.squid.${name}.egress-restriction.fqdns != [];
          message = "myOpt.frappe-v16-compose.${name} requires at least one Squid egress FQDN before its Frappe tasks can run.";
        }
      ] ++ map (app: {
        assertion = !has-enabled-app app || is-v16-tag cfg.frappe.apps.${app}.branch;
        message = "${app} must use a v16.x.y version tag.";
      }) [
        "erpnext"
        "hrms"
        "crm"
        "helpdesk"
      ]
    ) instances);

    sops.secrets = mkMerge (mapAttrsToList (
        name: cfg: {
          ${cfg.frappe.envFile-key} = {inherit (cfg) sopsFile;};
        }
      )
      instances);

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${dirOf cfg.frappe.benchDir}' 0755 root root - -"
        "d '${dirOf cfg.frappe.bench-hash-path}' 0755 root root - -"
        "d '${cfg.frappe.sitesDir}' 0770 1000 0 - -"
        "z '${cfg.frappe.sitesDir}' 0770 1000 0 - -"
        "d '${cfg.frappe.logsDir}' 0770 1000 0 - -"
        "z '${cfg.frappe.logsDir}' 0770 1000 0 - -"
        "d '${cfg.frappe.backend.socket-folder}' 0750 1000 0 - -"
        "z '${cfg.frappe.backend.socket-folder}' 0750 1000 0 - -"
      ])
      instances);

    virtualisation.oci-containers.backend = "podman";
    systemd.services = mkMerge (
      mapAttrsToList (name: cfg: let
        configuratorUnit = "${outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName}.service";
      in {
        ${cfg.frappe.build.serviceName} = {
          wants = ["network-online.target"];
          after = ["network-online.target"];
          requiredBy = [configuratorUnit];
          before = [configuratorUnit];
          environment = {
            GCROOT = cfg.frappe.benchDir;
            HASH_FILE = cfg.frappe.bench-hash-path;
            APPS_JSON = cfg.appsJson;
            FRAPPE_BRANCH = cfg.frappe.branch;
            BUILD_IMAGE_TAG = cfg.frappe.build.tag;
            BENCH_INIT_SCRIPT = "${./bench-init.sh}";
            BENCH_DIR = cfg.frappe.benchDir;
          } // optionalAttrs (cfg.debug-log-file != null) {
            DEBUG_LOG_FILE = cfg.debug-log-file;
            BENCH_NETWORK_DIAGNOSTIC = "${./diagnose-bench-network.py}";
          };
          serviceConfig = {
            ExecStartPre = optionals (cfg.debug-log-file != null && !cfg.frappe.readOnlyMode) [
              (toString (prepare-debug-log-file cfg.debug-log-file))
            ];
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart =
              if cfg.frappe.readOnlyMode
              then (getExe (pkgs.writeShellScript "frappe-bench-store-readonly" (builtins.readFile ./bench-readonly.sh)))
              else [frappe-bench-store];
          };
        };
      })
      instances
      ++ mapAttrsToList (name: cfg: let
        serviceName = containerName: outerCfg.virtualisation.oci-containers.containers.${containerName}.serviceName;
        waitForSite = toString (wait-for-marker "site-ready-${name}" (site-ready-marker-path cfg) 3600);
      in {
        ${serviceName cfg.frappe.migrate.containerName}.serviceConfig = {
          ExecStartPre = [(toString (gate-migrate name cfg))];
          ExecStartPost = [(toString (record-migrate-fingerprint name cfg))];
        };

        ${serviceName cfg.frappe.configurator.containerName}.serviceConfig.ExecStartPre = [
          (toString (clear-marker "configured-${name}" (configured-marker-path cfg)))
        ];

        ${serviceName cfg.frappe.create-site.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre =
              optionals (cfg.debug-log-file != null) [
                (toString (prepare-debug-log-file cfg.debug-log-file))
              ]
              ++ [
                (toString (wait-for-marker "configured-${name}" (configured-marker-path cfg) 600))
              ];
            TimeoutStartSec = mkForce "30min";
          };
        };

        ${serviceName cfg.frappe.backend.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
        ${serviceName cfg.frappe.queue-long.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
        ${serviceName cfg.frappe.queue-short.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
        ${serviceName cfg.frappe.scheduler.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
        ${serviceName cfg.frappe.websocket.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
        ${serviceName cfg.frappe.frontend.containerName} = {
          path = [pkgs.coreutils];
          serviceConfig = {
            ExecStartPre = [waitForSite];
            TimeoutStartSec = mkForce "75min";
          };
        };
      })
      instances
      ++ mapAttrsToList (name: cfg: let
        squidHealthCheckUnit = "${outerCfg.myOpt.squid.${name}.health-check.serviceName}.service";
      in
        genAttrs
          (map (containerName: outerCfg.virtualisation.oci-containers.containers.${containerName}.serviceName) cfg.oci-containers)
          (_: {
            requires = [squidHealthCheckUnit];
            after = [squidHealthCheckUnit];
          })
      ) instances
    );
    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (
        name: cfg: let
          mariadb-socket = "${in-container-mariadb-socket-folder}/${builtins.baseNameOf cfg.mariadb-cfg.socket-path}";
          valkey-cache-socket = "${in-container-valkey-cache-socket-folder}/${builtins.baseNameOf cfg.valkey.cache.socket-path}";
          valkey-queue-socket = "${in-container-valkey-queue-socket-folder}/${builtins.baseNameOf cfg.valkey.queue.socket-path}";
          redis-health-check = socket: "${in-container-bench-dir}/env/bin/python /opt/healthcheck-redis.py ${escapeShellArg socket}";
          healthcheck-redis-volume = "${./healthcheck-redis.py}:/opt/healthcheck-redis.py:ro";
          frappe-base =
            [{autoStart = false;}]
            ++ [
              {
                inherit (cfg.frappe.base) image;
                user = "frappe";
                workdir = in-container-bench-dir;
                extraOptions = [
                  "--group-add=0"
                  "--tmpfs=${in-container-bench-dir}/config:rw,mode=0770"
                  "--cap-drop=ALL"
                  "--security-opt=no-new-privileges"
                  "--pids-limit=2048"
                ];
                volumes = [
                  "${cfg.frappe.benchDir}:${in-container-bench-dir}:O"
                  "${cfg.frappe.benchDir}${assets-path}:${in-container-bench-dir}${assets-path}:ro"
                ];
              }
            ];
          frappe-rw-state-volumes = [
            "${cfg.frappe.sitesDir}:${in-container-sites-dir}:rw"
            "${cfg.frappe.logsDir}:${in-container-bench-dir}/logs:rw"
          ];
          frappe-ro-sites-volumes = [
            "${cfg.frappe.sitesDir}:${in-container-sites-dir}:ro"
          ];
          frappe-valkey-socket-volumes = [
            "${builtins.dirOf cfg.valkey.cache.socket-path}:${in-container-valkey-cache-socket-folder}:ro"
            "${builtins.dirOf cfg.valkey.queue.socket-path}:${in-container-valkey-queue-socket-folder}:ro"
          ];
          frappe-db-and-valkey-socket-volumes =
            [
              "${builtins.dirOf cfg.mariadb-cfg.socket-path}:${in-container-mariadb-socket-folder}:ro"
            ]
            ++ frappe-valkey-socket-volumes;
        in {
          ${cfg.frappe.create-site.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.configurator.containerName];
                entrypoint = "bash";
                environmentFiles = optionals (!cfg.frappe.readOnlyMode) [
                  config.sops.secrets.${cfg.frappe.envFile-key}.path
                ];
                environment = {
                  SITE = cfg.frappe.siteName;
                  MARIADB_SOCKET = mariadb-socket;
                  VALKEY_CACHE_SOCKET = valkey-cache-socket;
                  VALKEY_QUEUE_SOCKET = valkey-queue-socket;
                  READONLY =
                    if cfg.frappe.readOnlyMode
                    then "1"
                    else "0";
                }
                // optionalAttrs (cfg.debug-log-file != null) {
                  DEBUG_LOG_FILE = cfg.debug-log-file;
                };
                volumes =
                  (
                    if cfg.frappe.readOnlyMode
                    then frappe-ro-sites-volumes
                    else frappe-rw-state-volumes
                  )
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [
                    "${./create-site.sh}:/opt/create-site.sh:ro"
                    "${./check-create-site-dependencies.py}:/opt/check-create-site-dependencies.py:ro"
                  ]
                  ++ optionals (cfg.debug-log-file != null) [
                    "${cfg.debug-log-file}:${cfg.debug-log-file}"
                    "${./diagnose-create-site.py}:/opt/diagnose-create-site.py:ro"
                  ];
                cmd = ["/opt/create-site.sh"];
              }
            ]);

          ${cfg.frappe.migrate.containerName} = mkMerge (frappe-base
              ++ [
                {
                  dependsOn = [cfg.frappe.create-site.containerName];
                  entrypoint = "bash";
                  environment = {
                    SITE = cfg.frappe.siteName;
                    APPS = concatStringsSep " " (attrNames (filterAttrs (_: appCfg: appCfg.enable) cfg.frappe.apps));
                    MARIADB_SOCKET = mariadb-socket;
                    VALKEY_CACHE_SOCKET = valkey-cache-socket;
                    VALKEY_QUEUE_SOCKET = valkey-queue-socket;
                    READONLY =
                      if cfg.frappe.readOnlyMode
                      then "1"
                      else "0";
                  };
                  volumes =
                    optionals (!cfg.frappe.readOnlyMode) (
                      frappe-rw-state-volumes
                      ++ frappe-db-and-valkey-socket-volumes
                    )
                    ++ [
                      "${./migrate.sh}:/opt/migrate.sh:ro"
                      "${./check-migrate-dependencies.py}:/opt/check-migrate-dependencies.py:ro"
                    ];
                  cmd = ["/opt/migrate.sh"];
                }
              ]);

          ${cfg.frappe.configurator.containerName} = mkMerge (frappe-base
            ++ [
              {
                entrypoint = "bash";
                environment = {
                  MARIADB_SERVICE = "localhost";
                  MARIADB_SOCKET = mariadb-socket;
                  VALKEY_CACHE_SOCKET = valkey-cache-socket;
                  VALKEY_QUEUE_SOCKET = valkey-queue-socket;
                  SOCKETIO_PORT = socketio_port;
                  MAINTENANCE_MODE =
                    if cfg.frappe.readOnlyMode
                    then "1"
                    else "0";
                  ALLOW_READS_DURING_MAINTENANCE =
                    if cfg.frappe.readOnlyMode
                    then "1"
                    else "0";
                  HOST_NAME = "https://${cfg.modules.proxy-compose.hostname}";
                };
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [
                    "${./configurator.sh}:/opt/configurator.sh:ro"
                  ];
                cmd = ["/opt/configurator.sh"];
              }
            ]);

          ${cfg.frappe.backend.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options "${in-container-bench-dir}/env/bin/python /opt/healthcheck-backend.py ${escapeShellArgs [frappe-socket cfg.frappe.siteName in-container-sites-dir valkey-cache-socket valkey-queue-socket]}";
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [
                    "${cfg.frappe.backend.socket-folder}:${in-container-frappe-socket-folder}:rw"
                    "${./healthcheck-backend.py}:/opt/healthcheck-backend.py:ro"
                  ];
                cmd = [
                  "/home/frappe/frappe-bench/env/bin/gunicorn"
                  "--chdir=${in-container-sites-dir}"
                  "--bind"
                  "unix:${frappe-socket}"
                  "--umask=007"
                  "--threads=4"
                  "--workers=2"
                  "--worker-class=gthread"
                  "--worker-tmp-dir=/dev/shm"
                  "--timeout=120"
                  "--preload"
                  "frappe.app:application"
                ];
              }
            ]);

          ${cfg.frappe.queue-long.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options (redis-health-check valkey-queue-socket);
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [healthcheck-redis-volume];
                cmd = ["bench" "worker" "--queue" "long,default,short"];
              }
            ]);

          ${cfg.frappe.queue-short.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options (redis-health-check valkey-queue-socket);
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [healthcheck-redis-volume];
                cmd = ["bench" "worker" "--queue" "short,default"];
              }
            ]);

          ${cfg.frappe.scheduler.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options (redis-health-check valkey-queue-socket);
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [healthcheck-redis-volume];
                cmd = ["bench" "schedule"];
              }
            ]);

          ${cfg.frappe.websocket.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options "${redis-health-check valkey-queue-socket} && node -e 'const net=require(\"net\"); const socket=net.connect(${socketio_port}, \"127.0.0.1\"); socket.setTimeout(5000); socket.on(\"connect\", () => process.exit(0)); socket.on(\"error\", () => process.exit(1)); socket.on(\"timeout\", () => process.exit(1));'";
                volumes =
                  frappe-ro-sites-volumes
                  ++ frappe-valkey-socket-volumes
                  ++ [healthcheck-redis-volume];
                cmd = ["node" "/home/frappe/frappe-bench/apps/frappe/socketio.js"];
              }
            ]);

          ${cfg.frappe.frontend.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [
                  cfg.frappe.backend.containerName
                  cfg.frappe.websocket.containerName
                ];
                podman.sdnotify = "healthy";
                extraOptions = health-check-options "${in-container-bench-dir}/env/bin/python /opt/healthcheck-frontend.py";
                cmd = ["nginx-entrypoint.sh"];
                volumes =
                  frappe-ro-sites-volumes
                  ++ [
                    "${cfg.frappe.backend.socket-folder}:${in-container-frappe-socket-folder}:ro"
                    "${./healthcheck-frontend.py}:/opt/healthcheck-frontend.py:ro"
                  ];
                environment = {
                  BACKEND = "unix:${frappe-socket}";
                  FRAPPE_SITE_NAME_HEADER = cfg.frappe.siteName;
                  NGINX_LISTEN_PORT = "127.0.0.1:8080";
                  SOCKETIO = "127.0.0.1:${socketio_port}";
                  UPSTREAM_REAL_IP_ADDRESS = "127.0.0.1";
                  UPSTREAM_REAL_IP_HEADER = "X-Forwarded-For";
                  UPSTREAM_REAL_IP_RECURSIVE = "off";
                  PROXY_READ_TIMEOUT = "120";
                  CLIENT_MAX_BODY_SIZE = "50m";
                };
              }
            ]);
        }
      )
      instances);
  };
}
