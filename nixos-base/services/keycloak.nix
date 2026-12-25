{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.keycloak;
  healthPath = relativePath: "${removeSuffix "/" ("/" + removePrefix "/" relativePath)}/health/ready";
in {
  options.myOpt.keycloak = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
      settingOr = settingName: default: let
        value = cfg.modules.services.keycloak.settings.${settingName} or null;
      in
        if value == null
        then default
        else value;
      managementRelativePath = settingOr "http-management-relative-path" (settingOr "http-relative-path" "/");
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
        in-container.management-host = mkOption {
          type = types.singleLineStr;
          default = settingOr "http-management-host" "::1";
          readOnly = true;
        };
        in-container.management-port = mkOption {
          type = types.port;
          default = settingOr "http-management-port" 9000;
          readOnly = true;
        };
        in-container.management-relative-path = mkOption {
          type = types.singleLineStr;
          default = managementRelativePath;
          readOnly = true;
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
        readiness-check = {
          ip-socket = mkOption {
            type = types.singleLineStr;
            default = "${cfg.in-container.management-host}:${toString cfg.in-container.management-port}";
            apply = socket:
              if hasPrefix "/" socket
              then socket
              else pkgs.myLib.bracketIpv6 socket;
            description = "Host-side TCP socket or Unix socket path used to probe the Keycloak management interface.";
          };
          path = mkOption {
            type = types.singleLineStr;
            default = healthPath cfg.in-container.management-relative-path;
            description = "Absolute path to the Keycloak readiness endpoint.";
          };
          timeout = mkOption {
            type = types.ints.positive;
            default = 15 * 60;
            description = "Maximum time in seconds to wait for Keycloak initialization and database health.";
          };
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
    assertions = concatLists (mapAttrsToList (name: cfg: let
        otherInstances = removeAttrs instances [name];
        containerCfg = outerCfg.containers.${cfg.container.name};
        netnsCfg =
          if cfg.netns-id == null
          then null
          else outerCfg.myOpt.netns.${cfg.netns-id} or null;
        usesUnixSocket = hasPrefix "/" cfg.readiness-check.ip-socket;
      in [
        {
          assertion = all (otherCfg: cfg.container.name != otherCfg.container.name) (attrValues otherInstances);
          message = "myOpt.keycloak.${name}.container.name must be unique across Keycloak instances.";
        }
        {
          assertion = all (otherCfg: cfg.readyServiceName != otherCfg.readyServiceName) (attrValues otherInstances);
          message = "myOpt.keycloak.${name}.readyServiceName must be unique across Keycloak instances.";
        }
        {
          assertion = hasPrefix "/" cfg.in-container.management-relative-path;
          message = "myOpt.keycloak.${name}.in-container.management-relative-path must start with '/'.";
        }
        {
          assertion = hasPrefix "/" cfg.readiness-check.path;
          message = "myOpt.keycloak.${name}.readiness-check.path must be absolute.";
        }
        {
          assertion =
            usesUnixSocket
            || (
              !containerCfg.privateNetwork
              && (
                containerCfg.networkNamespace == null
                || (
                  netnsCfg != null
                  && netnsCfg.enable
                  && containerCfg.networkNamespace == netnsCfg.nsPath
                )
              )
            );
          message = "myOpt.keycloak.${name}.readiness-check.ip-socket must be a bind-mounted Unix socket unless the readiness unit shares the container's host network or enabled myOpt.netns namespace.";
        }
      ])
      instances);

    systemd.services = mkMerge (mapAttrsToList (_: cfg: let
        usesUnixSocket = hasPrefix "/" cfg.readiness-check.ip-socket;
        healthUrl =
          if usesUnixSocket
          then "http://localhost${cfg.readiness-check.path}"
          else "http://${cfg.readiness-check.ip-socket}${cfg.readiness-check.path}";
        curlCommand = concatStringsSep " " ([
            "curl"
            "--silent"
            "--show-error"
            "--fail"
            "--connect-timeout"
            "3"
            "--max-time"
            "10"
          ]
          ++ optionals usesUnixSocket [
            "--unix-socket=${escapeShellArg cfg.readiness-check.ip-socket}"
          ]
          ++ [(escapeShellArg healthUrl)]);
      in {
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
              if response="$(${curlCommand})" \
                && jq --exit-status '
                  .status == "UP"
                  and all(.checks[]?; .status == "UP")
                  and any(.checks[]?; .name == "Keycloak Initialized" and .status == "UP")
                  and any(.checks[]?; .name == "Keycloak database connections async health check" and .status == "UP")
                ' <<< "$response" >/dev/null 2>&1; then
                echo "Keycloak initialization and database health checks are UP."
                exit 0
              fi
              if (( SECONDS - start >= ${toString cfg.readiness-check.timeout} )); then
                echo "Keycloak did not pass initialization and database health checks within ${toString cfg.readiness-check.timeout} seconds." >&2
                if [[ -n "$response" ]]; then
                  printf '%s\n' "$response" >&2
                fi
                exit 1
              fi
              sleep 5
            done
          '';
        };
      })
      instances);

    containers = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.container.name} = {
          config = {config, ...}: {
            assertions = [
              {
                assertion = (config.services.keycloak.settings.health-enabled or false) == true;
                message = "myOpt.keycloak.${cfg.container.name} requires services.keycloak.settings.health-enabled to be true.";
              }
              {
                assertion = (config.services.keycloak.settings.metrics-enabled or false) == true;
                message = "myOpt.keycloak.${cfg.container.name} requires services.keycloak.settings.metrics-enabled to be true for the database health check.";
              }
              {
                assertion = (config.services.keycloak.settings.http-management-health-enabled or false) == true;
                message = "myOpt.keycloak.${cfg.container.name} requires services.keycloak.settings.http-management-health-enabled to be true.";
              }
              {
                assertion = (config.services.keycloak.settings.http-management-host or null) != null && elem config.services.keycloak.settings.http-management-host ["127.0.0.1" "::1" "localhost"];
                message = "myOpt.keycloak.${cfg.container.name} requires services.keycloak.settings.http-management-host to bind to loopback.";
              }
              {
                assertion = (config.services.keycloak.settings.http-management-scheme or null) == "http";
                message = "myOpt.keycloak.${cfg.container.name} requires services.keycloak.settings.http-management-scheme to be 'http'.";
              }
              {
                assertion = (config.services.keycloak.settings.legacy-observability-interface or false) == false;
                message = "myOpt.keycloak.${cfg.container.name} must not enable legacy-observability-interface.";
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
                  http-management-host = mkDefault cfg.in-container.management-host;
                  http-management-port = mkDefault cfg.in-container.management-port;
                  http-management-scheme = mkDefault "http";
                  http-management-relative-path = mkDefault cfg.in-container.management-relative-path;
                  legacy-observability-interface = mkDefault false;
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
