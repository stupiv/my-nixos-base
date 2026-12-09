{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.mariadb;
in {
  options.myOpt.mariadb = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules.services.mysql = mkOption {
          type = types.anything;
          default = {};
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        dataDir = mkOption {
          type = types.singleLineStr;
        };
        socket-path = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\.sock$";
          default = "/run/${cfg.container.name}/mariadb/mariadb.sock";
        };
        root-password-credential-name = mkOption {
          type = types.strMatching "^[^/:]+$";
          default = "${name}-mariadb-root-password";
        };
        sops = {
          sopsFile = mkOption {
            type = types.anything;
          };
          rootPassword-key = mkOption {
            type = types.singleLineStr;
          };
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: let
        inherit (outerCfg.ids) uids gids;
      in [
        "d '${dirOf cfg.socket-path}' 0711 ${toString uids.mysql} ${toString gids.mysql} - -"
        "d '${cfg.dataDir}' 0711 ${toString uids.mysql} ${toString gids.mysql} - -"
      ])
      instances);

    sops.secrets = mapAttrs' (name: cfg: nameValuePair cfg.sops.rootPassword-key {inherit (cfg.sops) sopsFile;}) instances;

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          privateNetwork = true;
          extraFlags = [
            "--load-credential=${cfg.root-password-credential-name}:${outerCfg.sops.secrets.${cfg.sops.rootPassword-key}.path}"
            "--bind=${dirOf cfg.socket-path}:${dirOf cfg.socket-path}:idmap"
            "--bind=${cfg.dataDir}:${cfg.dataDir}:idmap"
          ];
          config = {config, ...} @ containerArgs: let
            containerCfg = containerArgs.config;
          in {
            services.mysql = mkMerge [
              cfg.modules.services.mysql
              {
                enable = true;
                inherit (cfg) dataDir;
                package = mkDefault cfg.modules.services.mysql.package;
                settings = {
                  mysqld.socket = cfg.socket-path;
                  client-server.socket = cfg.socket-path;
                };
              }
            ];
            systemd.services.mysql.serviceConfig = {
              ReadWritePaths = [(dirOf cfg.socket-path)];
            };
            systemd.services.mariadb-create-root-password = {
              wantedBy = ["multi-user.target"];
              after = ["mysql.service"];
              wants = ["mysql.service"];
              path = [pkgs.coreutils];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                ImportCredential = cfg.root-password-credential-name;
                CapabilityBoundingSet = "";
                DevicePolicy = "closed";
                LockPersonality = true;
                NoNewPrivileges = true;
                PrivateDevices = true;
                PrivateTmp = true;
                ProtectClock = true;
                ProtectControlGroups = true;
                ProtectHome = true;
                ProtectHostname = true;
                ProtectKernelLogs = true;
                ProtectKernelModules = true;
                ProtectKernelTunables = true;
                ProtectSystem = "strict";
                RestrictAddressFamilies = ["AF_UNIX"];
                RestrictRealtime = true;
                RestrictSUIDSGID = true;
                SystemCallArchitectures = "native";
              };
              script = ''
                socket=${containerCfg.services.mysql.settings.mysqld.socket}
                mariadb=${containerCfg.services.mysql.package}/bin/mariadb
                ready=0
                for ((i = 0; i < 30; i++)); do
                  if "$mariadb" --socket="$socket" -u root -N -e 'SELECT 1' >/dev/null 2>&1; then
                    ready=1
                    break
                  fi
                  sleep 1
                done
                if [ "$ready" -ne 1 ]; then
                  echo "MariaDB did not become ready on $socket" >&2
                  exit 1
                fi
                rootPassword="$(< "$CREDENTIALS_DIRECTORY/${cfg.root-password-credential-name}")"
                printf "ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('%s');\n" \
                  "$rootPassword" \
                  | "$mariadb" --socket="$socket" -u root -N
                "$mariadb" --socket="$socket" -u root -N -e "SELECT CONCAT('DROP USER ', QUOTE(User), '@', QUOTE(Host), ';') FROM mysql.global_priv WHERE LENGTH(User) = 0" \
                  | "$mariadb" --socket="$socket" -u root -N
              '';
            };
          };
        };
      })
      instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          set-cgroup-parent = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
