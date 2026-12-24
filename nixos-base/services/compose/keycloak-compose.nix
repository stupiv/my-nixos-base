{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.keycloak-compose;
in {
  options.myOpt.keycloak-compose = mkOption {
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
          keycloak = mkOption {
            type = types.anything;
            default = {};
          };
          postgresql = mkOption {
            type = types.anything;
            default = {};
          };
          proxy-compose = mkOption {
            type = types.anything;
            default = {};
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        database.port = mkOption {
          type = types.port;
        };
        proxy-compose-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        keycloak-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sleep-on-idle-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id};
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
        readiness-check.timeout = mkOption {
          type = types.ints.positive;
          default = 15 * 60;
          description = "Maximum time in seconds to wait for Keycloak initialization and database health.";
        };
        netns-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
      };
    }));
  };

  config = mkIf (instances != {}) (mkMerge [
    (let
      mk-unix-socket = name: "/run/${name}/keycloak/keycloak.sock";
    in {
      myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.netns-id}.enable = mkForce false;
        })
        instances);

      myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.sleep-on-idle-id} = {
            endpoints.default = {
              origin.ip-socket = mk-unix-socket name;
            };
          };
        })
        instances);

      systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
          "d '${builtins.dirOf (mk-unix-socket name)}' 0711 root root - -"
        ])
        instances);

      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            extraFlags = [
              "--bind=${builtins.dirOf (mk-unix-socket name)}:${builtins.dirOf (mk-unix-socket name)}:rootidmap"
            ];
            privateNetwork = mkForce true;
            config = {config, ...} @ containerArgs: let
              containerCfg = containerArgs.config;
            in {
              imports = [
                ../systemd-socket-proxyd.nix
              ];
              myOpt.systemd-socket-proxyd."keycloak-proxy-${name}" = {
                origin = {
                  host = containerCfg.services.keycloak.settings.http-host;
                  port = containerCfg.services.keycloak.settings.http-port;
                  serviceName = "keycloak";
                };
                proxy.ip-socket = mk-unix-socket name;
              };
            };
          };
        })
        instances);
    }) # See https://github.com/systemd/systemd/pull/41838
    {
      assertions = concatLists (mapAttrsToList (name: cfg: let
          otherInstances = removeAttrs instances [name];
        in [
          {
            assertion = all (otherCfg: cfg.readyServiceName != otherCfg.readyServiceName) (attrValues otherInstances);
            message = "myOpt.keycloak-compose.${name}.readyServiceName must be unique across Keycloak Compose instances.";
          }
        ])
        instances);

      systemd.services = mkMerge (mapAttrsToList (name: cfg: {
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
                if response="$(curl --silent --show-error --connect-timeout 3 --max-time 10 http://[::1]:9000/health/ready)" \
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
                  printf '%s\\n' "$response" >&2
                  exit 1
                fi
                sleep 5
              done
            '';
          };
        })
        instances);

      myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.netns-id} = {
            enable = true;
            set-network-namespace = {
              systemd-services = [cfg.readyServiceName];
              oci-containers = [];
              nixos-containers = [cfg.container.name];
            };
          };
        })
        instances);

      myOpt.proxy-compose = mapAttrs' (name: cfg:
        nameValuePair cfg.proxy-compose-id (mkMerge [
          cfg.modules.proxy-compose
          {
            enable = true;
            inherit (cfg) sleep-on-idle-id;
            modules.sleep-on-idle = {
              endpoints.default = {
                readyUnits = [outerCfg.myOpt.keycloak.${cfg.keycloak-id}.readyUnit];
                inherit (cfg) netns-id;
                origin = {
                  inherit (outerCfg.myOpt.keycloak.${cfg.keycloak-id}) host port;
                };
              };
              set-cgroup-parent.systemd-services = [];
              set-cgroup-parent.oci-containers = [];
              set-cgroup-parent.nixos-containers = [cfg.container.name];
            };
          }
        ]))
      instances;

      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            ephemeral = true;
            autoStart = false;
            privateUsers = "pick";
            privateNetwork = false;
            config.nixpkgs.pkgs = pkgs;
          };
        })
        instances);

      myOpt.keycloak = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.keycloak-id} = mkMerge [
            cfg.modules.keycloak
            {
              enable = true;
              container.name = cfg.container.name;
              inherit (cfg) sleep-on-idle-id netns-id;
              database = {
                inherit (cfg.database) port;
                type = "postgresql";
                createLocally = false;
                host = "/run/postgresql";
              };
              hostname = "https://${cfg.modules.proxy-compose.hostname}";
              modules.services.keycloak.settings = {
                health-enabled = mkForce true;
                metrics-enabled = mkForce true;
                http-management-health-enabled = mkForce true;
                http-management-host = mkForce "::1";
                http-management-port = mkForce 9000;
                http-management-scheme = mkForce "http";
                http-management-relative-path = mkForce "/";
              };
            }
          ];
        })
        instances);

      myOpt.postgresql = mapAttrs' (name: cfg:
        nameValuePair name (mkMerge [
          cfg.modules.postgresql
          {
            enable = true;
            container.name = cfg.container.name;
            inherit (cfg) sleep-on-idle-id netns-id;
            inherit (cfg.database) port;
            modules.services.postgresql = {
              ensureDatabases = ["keycloak"];
              ensureUsers = [
                {
                  name = "keycloak";
                  ensureDBOwnership = true;
                }
              ];
            };
          }
        ]))
      instances;
    }
  ]);
}
