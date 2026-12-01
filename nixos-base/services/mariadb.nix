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
        container.name = mkOption {
          type = types.singleLineStr;
        };
        # shared-dir = mkOption {
        #   type = types.strMatching "^/.+[^/]$";
        # };
        # shared-run-dir = mkOption {
        #   type = types.strMatching "^/.+[^/]$";
        #   default = "/run/${cfg.container.name}";
        # };
        # data-dir-name = mkOption {
        #   type = types.strMatching "^[^/]+$";
        # };
        # socket-dir-name = mkOption {
        #   type = types.strMatching "^[^/]+$";
        #   default = "mariadb";
        # };
        # socket-name = mkOption {
        #   type = types.strMatching "^[^/]+\\.sock$";
        #   default = "mariadb.sock";
        # };
        # socket-path = mkOption {
        #   type = types.strMatching "^/run/[^/]+/.+\.sock$";
        #   default = "${cfg.shared-run-dir}/${cfg.socket-dir-name}/${cfg.socket-name}";
        #   readOnly = true;
        # };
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
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        # containerCfg = mkOption {
        #   type = types.anything;
        #   default = outerCfg.containers.${cfg.container.name}.config;
        #   readOnly = true;
        # };
      };
    }));
  };

  config = mkIf (enabled != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: let
        inherit (outerCfg.ids) uids gids;
        # inherit (cfg.containerCfg.ids) uids gids;
      in [
        "d '${dirOf cfg.socket-path}' 0711 ${toString uids.mysql} ${toString gids.mysql} - -"
        "d '${cfg.dataDir}' 0711 ${toString uids.mysql} ${toString gids.mysql} - -"
        # "d '${cfg.shared-dir}' 0711 - - - -"
        # "d '${cfg.shared-run-dir}' 0711 - - - -"
      ])
      enabled);

    sops.secrets = mapAttrs' (name: cfg: nameValuePair cfg.sops.rootPassword-key {inherit (cfg.sops) sopsFile;}) enabled;

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--load-credential=${cfg.root-password-credential-name}:${outerCfg.sops.secrets.${cfg.sops.rootPassword-key}.path}"
            "--bind=${dirOf cfg.socket-path}:${dirOf cfg.socket-path}:idmap"
            "--bind=${cfg.dataDir}:${cfg.dataDir}:idmap"
            # "--bind=${cfg.shared-dir}:${cfg.shared-dir}:rootidmap"
            # "--bind=${cfg.shared-run-dir}:${cfg.shared-run-dir}:rootidmap"
          ];
          config = {config, ...} @ containerArgs: let
            containerCfg = containerArgs.config;
          in {
            systemd.tmpfiles.rules = [
              # "d '${cfg.shared-dir}' 0711 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
              # "d '${cfg.shared-dir}/${cfg.data-dir-name}' 0700 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
              # "d '${dirOf cfg.socket-path}' 0755 ${toString containerCfg.ids.uids.mysql} ${toString containerCfg.ids.gids.mysql} - -"
            ];
            services.mysql = mkMerge [
              cfg.modules.services.mysql
              {
                enable = true;
                inherit (cfg) dataDir;
                package = mkDefault cfg.modules.services.mysql.package;
                settings.mysqld.socket = cfg.socket-path;
                # dataDir = "${cfg.shared-dir}/${cfg.data-dir-name}";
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

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = {
          set-network-namespace = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (name: cfg: cfg.netns-id != null) enabled));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          set-cgroup-parent = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) enabled));
  };
}
