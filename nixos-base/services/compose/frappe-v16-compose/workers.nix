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
  in-container-mariadb-socket-folder = "/run/mysqld";
  in-container-valkey-cache-socket-folder = "/run/valkey-cache";
  in-container-valkey-queue-socket-folder = "/run/valkey-queue";
  in-container-sites-dir = "${in-container-bench-dir}/sites";

  health-check-options = command: [
    "--health-cmd=${command}"
    "--health-interval=10s"
    "--health-timeout=15s"
    "--health-start-period=60s"
    "--health-retries=6"
  ];

  site-ready-marker-path = cfg:
    if cfg.frappe.readOnlyMode
    then "${cfg.frappe.sitesDir}/${cfg.frappe.siteName}/.site-created"
    else "${cfg.frappe.sitesDir}/${cfg.frappe.siteName}/.site-migrated";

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
in {
  config = mkIf (instances != {}) {
    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
      serviceName = containerName: outerCfg.virtualisation.oci-containers.containers.${containerName}.serviceName;
      waitForSite = toString (wait-for-marker "site-ready-${name}" (site-ready-marker-path cfg) 3600);
    in {
      ${serviceName cfg.frappe.queue-long.containerName} = {
        path = [pkgs.coreutils];
        serviceConfig = {
          ExecStartPre = [waitForSite];
          TimeoutStartSec = mkForce "75min";
          Restart = "always";
        };
      };
    }) instances);

    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (name: cfg: let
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


      /*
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


      */
    }) instances);
  };
}
