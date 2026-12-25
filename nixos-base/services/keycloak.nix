{
  config,
  lib,
  pkgs,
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
        readyServiceName = mkOption {
          type = types.singleLineStr;
          default = "keycloak-ready-${name}";
        };
        readyUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.readyServiceName}.service";
          readOnly = true;
        };
        readiness-check.timeout = mkOption {
          type = types.ints.positive;
          default = 15 * 60;
          description = "Maximum time in seconds to wait for Keycloak initialization and database health.";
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
    systemd.services = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.readyServiceName} = {
          bindsTo = ["container@${cfg.container.name}.service"];
          after = ["container@${cfg.container.name}.service"];
          path = [pkgs.coreutils pkgs.curl pkgs.jq];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "${toString (cfg.readiness-check.timeout + 15)}s";
          };
          script = ''
            set -euo pipefail
            start=$SECONDS
            response=""
            while true; do
              if response="$(curl --silent --connect-timeout 3 --max-time 10 --fail ${escapeShellArg ("http://" + pkgs.myLib.bracketIpv6 "${cfg.modules.services.keycloak.settings.http-management-host or "127.0.0.1"}:${toString (cfg.modules.services.keycloak.settings.http-management-port or 9000)}" + removeSuffix "/" ("/" + removePrefix "/" (cfg.modules.services.keycloak.settings.http-management-relative-path or (cfg.modules.services.keycloak.settings.http-relative-path or "/"))) + "/health/ready")})" \
                && jq --exit-status '
                  .status == "UP"
                  and all(.checks[]?; .status == "UP")
                  and any(.checks[]?; .name == "Keycloak Initialized" and .status == "UP")
                  and any(.checks[]?; ((.name // "") | ascii_downcase | contains("database")) and .status == "UP")
                ' <<< "$response" >/dev/null 2>&1; then
                echo "Keycloak initialization and database health checks are UP."
                exit 0
              fi
              if (( SECONDS - start >= ${toString cfg.readiness-check.timeout} )); then
                echo "Keycloak did not pass initialization and database health checks within ${toString cfg.readiness-check.timeout} seconds." >&2
                echo "$response" >&2
                exit 1
              fi
              sleep 5
            done
          '';
        };
      })
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          config = {config, ...}: {
            assertions = [
              {
                assertion = config.services.keycloak.settings.health-enabled;
                message = "myOpt.keycloak.${name} requires Keycloak health checks to be enabled.";
              }
              {
                assertion = config.services.keycloak.settings.metrics-enabled;
                message = "myOpt.keycloak.${name} requires Keycloak metrics to be enabled for the database health check.";
              }
              {
                assertion = config.services.keycloak.settings.http-management-health-enabled;
                message = "myOpt.keycloak.${name} requires health checks to remain on the management interface.";
              }
              {
                assertion = builtins.elem config.services.keycloak.settings.http-management-host ["127.0.0.1" "::1" "localhost"];
                message = "myOpt.keycloak.${name} requires the Keycloak management interface to bind to loopback.";
              }
            ];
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
                  health-enabled = mkDefault true;
                  metrics-enabled = mkDefault true;
                  http-management-health-enabled = mkDefault true;
                  http-management-host = mkDefault "127.0.0.1";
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

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id}.set-network-namespace = {
          nixos-containers = [cfg.container.name];
          systemd-services = [cfg.readyServiceName];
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
