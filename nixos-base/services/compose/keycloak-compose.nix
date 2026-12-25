{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.keycloak-compose;
  mk-management-socket = name: "/run/${name}/keycloak/management.sock";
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
              myOpt.systemd-socket-proxyd."keycloak-health-${name}" = {
                origin = {
                  host = outerCfg.myOpt.keycloak.${cfg.keycloak-id}.in-container.management-host;
                  port = outerCfg.myOpt.keycloak.${cfg.keycloak-id}.in-container.management-port;
                  serviceName = "keycloak";
                };
                proxy.ip-socket = mk-management-socket name;
              };
              systemd.sockets."keycloak-health-${name}".socketConfig.SocketMode = "0600";
            };
          };
        })
        instances);
    }) # See https://github.com/systemd/systemd/pull/41838
    {
      myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.netns-id} = {
            enable = true;
            set-network-namespace = {
              systemd-services = [];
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
              readiness-check.ip-socket = mk-management-socket name;
              database = {
                inherit (cfg.database) port;
                type = "postgresql";
                createLocally = false;
                host = "/run/postgresql";
              };
              hostname = "https://${cfg.modules.proxy-compose.hostname}";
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
