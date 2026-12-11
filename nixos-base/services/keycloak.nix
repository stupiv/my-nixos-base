{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.keycloak;
in {
  options.myOpt.keycloak = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules = {
          services.keycloak = mkOption {
            default = {};
            type = types.anything;
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        host = mkOption {
          type = types.singleLineStr;
          default = "::1";
        };
        port = mkOption {
          type = types.port;
        };
        package = mkOption {
          type = types.package;
        };
        database = {
          type = mkOption {
            type = types.anything;
          };
          host = mkOption {
            type = types.anything;
          };
          createLocally = mkOption {
            type = types.anything;
          };
          port = mkOption {
            type = types.port;
          };
        };
        hostname = mkOption {
          type = types.anything;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          config = {config, ...} @ innerArgs: let
            innerCfg = innerArgs.config;
          in {
            services.keycloak = mkMerge [
              cfg.modules.services.keycloak
              {
                enable = true;
                inherit (cfg) package;
                plugins = optionals (hasPrefix "/" cfg.database.host) (with cfg.package.plugins; [
                  junixsocket-common
                  junixsocket-native-common
                ]);
                database = {
                  inherit (cfg.database) type host createLocally port;
                };
                settings = {
                  inherit (cfg) hostname;
                  http-host = cfg.host;
                  http-port = cfg.port;
                  http-enabled = mkDefault true;
                  proxy-headers = mkDefault "xforwarded";
                };
              }
            ];
            systemd.services.keycloak.serviceConfig = {
              NoNewPrivileges = true;
              PrivateTmp = true;
              PrivateDevices = true;
              PrivateIPC = true;
              PrivateMounts = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              ProtectClock = true;
              ProtectControlGroups = true;
              ProtectHostname = true;
              ProtectKernelLogs = true;
              ProtectKernelModules = true;
              ProtectKernelTunables = true;
              ProtectProc = "invisible";
              DevicePolicy = "closed";
              DeviceAllow = "";
              CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE"];
              KeyringMode = "private";
              LimitCORE = 0;
              LockPersonality = true;
              RemoveIPC = true;
              RestrictAddressFamilies = [
                "AF_INET"
                "AF_INET6"
                "AF_UNIX"
                "AF_NETLINK"
              ];
              RestrictNamespaces = true;
              RestrictRealtime = true;
              RestrictSUIDSGID = true;
              SystemCallArchitectures = "native";
              SystemCallFilter = [
                "@system-service"
                "mincore"
                "~@privileged"
              ];
              SystemCallErrorNumber = "EPERM";
              UMask = "0077";
            };
          };
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id}.set-network-namespace = {
          nixos-containers = [cfg.container.name];
        };
      })
      (filterAttrs (name: cfg: cfg.netns-id != null) instances));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id}.set-cgroup-parent = {
          nixos-containers = [cfg.container.name];
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
