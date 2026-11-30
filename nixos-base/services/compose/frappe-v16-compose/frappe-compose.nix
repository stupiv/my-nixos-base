{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (_: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;

  in-container-bench-dir = "/home/frappe/frappe-bench";
  assets-path = "/sites/assets";
  in-container-mariadb-data-dir = "/var/lib/mysql";
  in-container-valkey-data-dir = "/data";
  in-container-frappe-socket-folder = "/run/frappe";
  in-container-mariadb-socket-folder = "/run/mysqld";
  in-container-valkey-cache-socket-folder = "/run/valkey-cache";
  in-container-valkey-queue-socket-folder = "/run/valkey-queue";
  mariadb-socket-name = "mysqld.sock";
  valkey-socket-name = "valkey.sock";
  frappe-socket-name = "gunicorn.sock";
  socketio_port = "9000";
  mk-container-names = cfg:
    with cfg; [
      mariadb.containerName
      valkey.cache.containerName
      valkey.queue.containerName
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
  in-container-sites-dir = "${in-container-bench-dir}/sites";
  in-container-logs-dir = "${in-container-bench-dir}/logs";
  mariadb-socket = "${in-container-mariadb-socket-folder}/${mariadb-socket-name}";
  valkey-cache-socket = "${in-container-valkey-cache-socket-folder}/${valkey-socket-name}";
  valkey-queue-socket = "${in-container-valkey-queue-socket-folder}/${valkey-socket-name}";
  frappe-socket = "${in-container-frappe-socket-folder}/${frappe-socket-name}";

  mkAppsJson = name: cfg: let
    enabledApps = filterAttrs (_: a: a.enable) cfg.frappe.apps;
    appsList = mapAttrsToList (_: a: {inherit (a) url branch;}) enabledApps;
  in
    pkgs.writeText "apps-${name}.json" (builtins.toJSON appsList);

  frappe-bench-store = getExe (pkgs.writeShellApplication {
    name = "frappe-bench-store";
    runtimeInputs = with pkgs; [podman nix coreutils gnugrep gnused];
    text = builtins.readFile ./frappe-bench-store.sh;
  });

  bench-init-script = pkgs.writeScript "bench-init.sh" (builtins.readFile ./bench-init.sh);
  create-site-script = pkgs.writeScript "create-site.sh" (builtins.readFile ./create-site.sh);
  migrate-script = pkgs.writeScript "migrate.sh" (builtins.readFile ./migrate.sh);
  configurator-script = pkgs.writeScript "configurator.sh" (builtins.readFile ./configurator.sh);
in {
  config = mkIf (enabled != {}) {
    assertions = concatLists (mapAttrsToList (name: cfg: [
        {
          assertion = !(cfg.frappe.apps ? "erpnext") || cfg.frappe.build.tag == cfg.frappe.apps.erpnext.branch;
          message = "ERPNext tag and build tag are one. See https://raw.githubusercontent.com/frappe/frappe_docker/main/docker-bake.hcl";
        }
        {
          assertion = !(cfg.frappe.apps ? "helpdesk") || cfg.frappe.apps ? "telephony";
          message = "Helpdesk requires Telephony. See https://github.com/frappe/helpdesk";
        }
      ])
      enabled);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = mkMerge [
          cfg.modules.netns
          {
            enable = true;
            set-network-namespace = {
              oci-containers = mk-container-names cfg;
              systemd-services = [];
              nixos-containers = [];
            };
          }
        ];
      })
      enabled);

    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            inherit (cfg) netns-id sleep-on-idle-id;
          }
        ];
      })
      (filterAttrs (_: cfg: cfg.squid.enable) enabled));

    sops.secrets = mkMerge (mapAttrsToList (
        name: cfg: {
          ${cfg.frappe.envFile-key} = {inherit (cfg) sopsFile;};
          ${cfg.mariadb.envFile-key} = {inherit (cfg) sopsFile;};
        }
      )
      enabled);

    myOpt.proxy-compose =
      mapAttrs' (name: cfg: (nameValuePair cfg.proxy-compose-id (mkMerge [
        cfg.modules.proxy-compose
        {
          enable = true;
          inherit (cfg) sleep-on-idle-id;
          modules = {
            sleep-on-idle = {
              health-check.path = "/api/method/ping";
              endpoints.default = {
                origin = {
                  host = "127.0.0.1";
                  port = 8080;
                };
                proxy = {inherit (cfg) netns-id;};
              };
              set-cgroup-parent.systemd-services = with cfg.frappe; [
                build.serviceName
              ];
              set-cgroup-parent.oci-containers = mk-container-names cfg;
            };
          };
        }
      ])))
      enabled;

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.frappe.sitesDir}' 0770 1000 0 - -"
        "d '${cfg.frappe.logsDir}' 0770 1000 0 - -"
        "d '${cfg.frappe.backend.socket-folder}' 0750 1000 0 - -"
        "d '${cfg.mariadb.stateDir}' 0700 999 999 - -"
        "d '${cfg.mariadb.socket-folder}' 0750 999 0 - -"
        "d '${cfg.valkey.stateDir}' 0750 999 0 - -"
        "d '${cfg.valkey.queue.stateDir}' 0700 999 0 - -"
        "Z '${cfg.valkey.queue.stateDir}' - 999 0 - -"
        "d '${cfg.valkey.cache.socket-folder}' 0750 999 0 - -"
        "d '${cfg.valkey.queue.socket-folder}' 0750 999 0 - -"
      ])
      enabled);

    virtualisation.oci-containers.backend = "podman";
    systemd.services = mkMerge (mapAttrsToList (name: cfg: (let
        configuratorUnit = "${outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName}.service";
      in {
        ${cfg.frappe.build.serviceName} = {
          wants = ["network-online.target"];
          after = ["network-online.target"];
          requiredBy = [configuratorUnit];
          before = [configuratorUnit];
          environment = {
            GCROOT = cfg.frappe.benchDir;
            APPS_JSON = toString (mkAppsJson name cfg);
            FRAPPE_BRANCH = cfg.frappe.branch;
            BUILD_IMAGE_TAG = cfg.frappe.build.tag;
            BENCH_INIT_SCRIPT = toString bench-init-script;
            BENCH_DIR = cfg.frappe.benchDir;
          };
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart =
              if cfg.frappe.readOnlyMode
              then (getExe (pkgs.writeShellScript "frappe-bench-store-readonly" (builtins.readFile ./bench-readonly.sh)))
              else [frappe-bench-store];
          };
        };
      }))
      enabled);
    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (
        name: cfg: let
          oci-base = [
            {
              autoStart = false;
              extraOptions = [
                # "--cap-drop=ALL"
                # "--security-opt=no-new-privileges"
                # "--image-volume=ignore"
                # "--ipc=private"
                # "--pid=private"
                # "--uts=private"
                # "--cgroupns=private"
                # "--ulimit=core=0:0"
              ];
            }
          ];
          valkey-base =
            oci-base
            ++ [
              {
                inherit (cfg.valkey) image;
                user = "999:0";
                extraOptions = [
                  "--pids-limit=256"
                  "--umask=0007"
                ];
              }
            ];
          frappe-base =
            oci-base
            ++ [
              {
                inherit (cfg.frappe.base) image;
                user = "frappe";
                workdir = in-container-bench-dir;
                extraOptions = [
                  "--group-add=0"
                  "--pids-limit=512"
                  "--umask=0007"
                ];
                volumes = [
                  "${cfg.frappe.benchDir}:${in-container-bench-dir}:O"
                  "${cfg.frappe.benchDir}${assets-path}:${in-container-bench-dir}${assets-path}:ro,noexec,nosuid,nodev"
                ];
              }
            ];
          frappe-rw-state-volumes = [
            "${cfg.frappe.sitesDir}:${in-container-sites-dir}:rw,noexec,nosuid,nodev"
            "${cfg.frappe.logsDir}:${in-container-logs-dir}:rw,noexec,nosuid,nodev"
          ];
          frappe-ro-sites-volumes = [
            "${cfg.frappe.sitesDir}:${in-container-sites-dir}:ro,noexec,nosuid,nodev"
          ];
          frappe-valkey-socket-volumes = [
            "${cfg.valkey.cache.socket-folder}:${in-container-valkey-cache-socket-folder}:ro,noexec,nosuid,nodev"
            "${cfg.valkey.queue.socket-folder}:${in-container-valkey-queue-socket-folder}:ro,noexec,nosuid,nodev"
          ];
          frappe-db-and-valkey-socket-volumes =
            [
              "${cfg.mariadb.socket-folder}:${in-container-mariadb-socket-folder}:ro,noexec,nosuid,nodev"
            ]
            ++ frappe-valkey-socket-volumes;
        in {
          ${cfg.mariadb.containerName} = mkMerge (oci-base
            ++ [
              {
                inherit (cfg.mariadb) image;
                user = "999:999";
                environmentFiles = [config.sops.secrets.${cfg.mariadb.envFile-key}.path];
                environment.MARIADB_AUTO_UPGRADE = "1";
                extraOptions = [
                  "--pids-limit=512"
                  "--umask=0027"
                ];
                cmd = [
                  "--skip-networking"
                  "--socket=${mariadb-socket}"
                  "--character-set-server=utf8mb4"
                  "--collation-server=utf8mb4_unicode_ci"
                  "--skip-character-set-client-handshake"
                ];
                volumes = [
                  "${cfg.mariadb.stateDir}:${in-container-mariadb-data-dir}:rw,noexec,nosuid,nodev"
                  "${cfg.mariadb.socket-folder}:${in-container-mariadb-socket-folder}:rw,noexec,nosuid,nodev"
                ];
              }
            ]);

          ${cfg.valkey.cache.containerName} = mkMerge (valkey-base
            ++ [
              {
                entrypoint = "sh";
                cmd = [
                  "-c"
                  "exec redis-server --port 0 --unixsocket ${valkey-cache-socket} --unixsocketperm 770 --save ''"
                ];
                volumes = [
                  "${cfg.valkey.cache.socket-folder}:${in-container-valkey-cache-socket-folder}:rw,noexec,nosuid,nodev"
                ];
              }
            ]);

          ${cfg.valkey.queue.containerName} = mkMerge (valkey-base
            ++ [
              {
                entrypoint = "sh";
                cmd = [
                  "-c"
                  "exec redis-server --port 0 --unixsocket ${valkey-queue-socket} --unixsocketperm 770 --dir ${in-container-valkey-data-dir}"
                ];
                volumes = [
                  "${cfg.valkey.queue.stateDir}:${in-container-valkey-data-dir}:rw,noexec,nosuid,nodev"
                  "${cfg.valkey.queue.socket-folder}:${in-container-valkey-queue-socket-folder}:rw,noexec,nosuid,nodev"
                ];
              }
            ]);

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
                };
                volumes =
                  (
                    if cfg.frappe.readOnlyMode
                    then frappe-ro-sites-volumes
                    else frappe-rw-state-volumes
                  )
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [
                    "${toString create-site-script}:/opt/create-site.sh:ro,nosuid,nodev"
                  ];
                cmd = ["/opt/create-site.sh"];
              }
            ]);

          ${cfg.frappe.migrate.containerName} = let
            enabledApps = attrNames (filterAttrs (_: appCfg: appCfg.enable) cfg.frappe.apps);
          in
            mkMerge (frappe-base
              ++ [
                {
                  dependsOn = [cfg.frappe.create-site.containerName];
                  entrypoint = "bash";
                  environment = {
                    SITE = cfg.frappe.siteName;
                    APPS = concatStringsSep " " enabledApps;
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
                      "${toString migrate-script}:/opt/migrate.sh:ro,nosuid,nodev"
                    ];
                  cmd = ["/opt/migrate.sh"];
                }
              ]);

          ${cfg.frappe.configurator.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [
                  cfg.mariadb.containerName
                  cfg.valkey.cache.containerName
                  cfg.valkey.queue.containerName
                ];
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
                  ++ [
                    "${toString configurator-script}:/opt/configurator.sh:ro,nosuid,nodev"
                  ];
                cmd = ["/opt/configurator.sh"];
              }
            ]);

          ${cfg.frappe.backend.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes
                  ++ [
                    "${cfg.frappe.backend.socket-folder}:${in-container-frappe-socket-folder}:rw,noexec,nosuid,nodev"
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
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes;
                cmd = ["bench" "worker" "--queue" "long,default,short"];
              }
            ]);

          ${cfg.frappe.queue-short.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes;
                cmd = ["bench" "worker" "--queue" "short,default"];
              }
            ]);

          ${cfg.frappe.scheduler.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                volumes =
                  frappe-rw-state-volumes
                  ++ frappe-db-and-valkey-socket-volumes;
                cmd = ["bench" "schedule"];
              }
            ]);

          ${cfg.frappe.websocket.containerName} = mkMerge (frappe-base
            ++ [
              {
                dependsOn = [cfg.frappe.migrate.containerName];
                volumes =
                  frappe-ro-sites-volumes
                  ++ frappe-valkey-socket-volumes;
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
                cmd = ["nginx-entrypoint.sh"];
                volumes =
                  frappe-ro-sites-volumes
                  ++ [
                    "${cfg.frappe.backend.socket-folder}:${in-container-frappe-socket-folder}:ro,noexec,nosuid,nodev"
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
      enabled);
  };
}
