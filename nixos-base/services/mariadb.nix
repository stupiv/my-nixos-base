{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.mariadb;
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
        container = mkOption {
          type = types.anything;
          default = {};
        };
        shared-dir = mkOption {
          type = types.strMatching "^/.+[^/]$";
        };
        shared-run-dir = mkOption {
          type = types.strMatching "^/.+[^/]$";
          default = "/run/${cfg.container.name}";
        };
        data-dir-name = mkOption {
          type = types.strMatching "^[^/]+$";
        };
        socket-dir-name = mkOption {
          type = types.strMatching "^[^/]+$";
          default = "mariadb";
        };
        socket-name = mkOption {
          type = types.strMatching "^[^/]+\\.sock$";
          default = "mariadb.sock";
        };
        socket-path = mkOption {
          type = types.strMatching "^/.+\\.sock$";
          readOnly = true;
          default = "${cfg.shared-run-dir}/${cfg.socket-dir-name}/${cfg.socket-name}";
        };
        root-password-credential-name = mkOption {
          type = types.strMatching "^[^/:]+$";
        };
        sops = {
          sopsFile = mkOption {
            type = types.anything;
          };
          rootPassword-key = mkOption {
            type = types.singleLineStr;
          };
        };
      };
    }));
  };

  config = mkIf (enabled != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.shared-dir}' 0711 - - - -"
        "d '${cfg.shared-run-dir}' 0711 - - - -"
      ])
      enabled);

    sops.secrets = mapAttrs' (name: cfg: nameValuePair cfg.sops.rootPassword-key {inherit (cfg.sops) sopsFile;}) enabled;

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--bind=${cfg.shared-dir}:${cfg.shared-dir}:rootidmap"
            "--bind=${cfg.shared-run-dir}:${cfg.shared-run-dir}:rootidmap"
            "--load-credential=${cfg.root-password-credential-name}:${outerCfg.sops.secrets.${cfg.sops.rootPassword-key}.path}"
          ];
          config = {config, ...} @ containerArgs: let
            containerCfg = containerArgs.config;
          in {
            systemd.tmpfiles.rules = [
              "d '${cfg.shared-dir}' 0711 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
              "d '${cfg.shared-dir}/${cfg.data-dir-name}' 0700 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
              "d '${dirOf cfg.socket-path}' 0755 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
            ];
            services.mysql = mkMerge [
              cfg.modules.services.mysql
              {
                enable = true;
                package = mkDefault (cfg.modules.services.mysql.package or pkgs.mariadb);
                dataDir = "${cfg.shared-dir}/${cfg.data-dir-name}";
                settings.mysqld.socket = mkDefault cfg.socket-path;
              }
            ];
            systemd.services.mysql.serviceConfig.ReadWritePaths = [cfg.shared-dir (dirOf cfg.socket-path)];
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
                for ((i = 0; i < 60; i++)); do
                  [ -S "$socket" ] && break
                  sleep 1
                done
                [ -S "$socket" ] || exit 1
                rootPassword="$(< "$CREDENTIALS_DIRECTORY/${cfg.root-password-credential-name}")"
                printf "ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('%s');\n" \
                  "$rootPassword" \
                  | ${containerCfg.services.mysql.package}/bin/mysql --socket="$socket" -u root -N
              '';
            };
          };
        };
      })
      enabled);
  };
}
