{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.plausible-compose;
in {
  options.myOpt.plausible-compose = mkOption {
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
          proxy-compose = mkOption {
            type = types.anything;
            default = {};
          };
          netns = mkOption {
            type = types.anything;
            default = {};
          };
        };
        shared-run-secrets = mkOption {
          type = types.singleLineStr;
          default = builtins.dirOf config.sops.secrets.${cfg.secretKeybaseFile-key}.path;
          readOnly = true;
        };
        secretKeybaseFile-key = mkOption {
          type = types.singleLineStr;
          default = "${name}/secretKeybaseFile";
          readOnly = true;
        };
        plausible = {
          package = mkOption {
            type = types.package;
            example = literalExpression ''pkgs.plausible'';
          };
          stateDir = mkOption {
            type = types.singleLineStr;
            example = "/var/lib/<name>/plausible_v_";
          };
        };
        postgresql = {
          package = mkOption {
            type = types.package;
            example = literalExpression ''pkgs.postgresql_18'';
          };
          stateDir = mkOption {
            type = types.singleLineStr;
            example = "/var/lib/<name>/postgresql_v18";
          };
        };
        clickhouse = {
          package = mkOption {
            type = types.package;
            example = literalExpression ''pkgs.clickhouse-lts'';
          };
          stateDir = mkOption {
            type = types.singleLineStr;
            example = "/var/lib/<name>/clickhouse_v____";
          };
        };
        proxy-compose-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        netns-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        containerCfg = mkOption {
          type = types.anything;
          default = outerCfg.containers.${cfg.container.name}.config;
          readOnly = true;
        };
      };
    }));
  };

  config = {
    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = mkMerge [
          cfg.modules.netns
          {
            enable = true;
            set-network-namespace = {
              systemd-services = [];
              oci-containers = [];
              nixos-containers = [cfg.container.name];
            };
          }
        ];
      })
      instances);

    myOpt.proxy-compose = mkMerge (mapAttrsToList (
        name: cfg: {
          ${cfg.proxy-compose-id} = mkMerge [
            cfg.modules.proxy-compose
            {
              enable = true;
              inherit (cfg) sleep-on-idle-id;
              modules.sleep-on-idle = {
                health-check.path = "/api/system/health/ready";
                endpoints.default = {
                  inherit (cfg) netns-id;
                  origin.port = cfg.containerCfg.services.plausible.server.port;
                };
                set-cgroup-parent.systemd-services = [];
                set-cgroup-parent.oci-containers = [];
                set-cgroup-parent.nixos-containers = [cfg.container.name];
              };
            }
          ];
        }
      )
      instances);

    sops.secrets =
      mapAttrs' (name: cfg: (nameValuePair cfg.secretKeybaseFile-key (mkForce {})))
      instances;

    containers = mkMerge (mapAttrsToList (
        name: cfg: {
          ${cfg.container.name} = mkMerge [
            {
              ephemeral = true;
              autoStart = false;
              # privateUsers = "pick";
              config.nixpkgs.pkgs = pkgs;
            }
            {
              bindMounts = {
                "/var/lib/private/plausible" = {
                  # plausible systemd is using DynamicUser;
                  hostPath = cfg.plausible.stateDir;
                  isReadOnly = false;
                };
                "/var/lib/${cfg.containerCfg.systemd.services.clickhouse.serviceConfig.StateDirectory}" = {
                  hostPath = cfg.clickhouse.stateDir;
                  isReadOnly = false;
                };
                ${cfg.containerCfg.services.postgresql.dataDir} = {
                  hostPath = cfg.postgresql.stateDir;
                  isReadOnly = false;
                };
                ${cfg.shared-run-secrets} = {
                  hostPath = cfg.shared-run-secrets;
                  isReadOnly = true;
                };
              };
              config = {config, ...}: let
                innerCfg = config;
              in {
                assertions = [
                  {assertion = innerCfg.systemd.services.plausible.serviceConfig.DynamicUser;} # because we are bind mounting at /var/lib/private/plausible
                ];

                services.plausible = {
                  inherit (cfg.plausible) package;
                  enable = true;
                  database = {
                    postgres.setup = true;
                    clickhouse.setup = true;
                  };
                  server = {
                    baseUrl = "https://${cfg.proxy-compose.hostname}/";
                    secretKeybaseFile = outerCfg.sops.secrets.${cfg.secretKeybaseFile-key}.path;
                  };
                };
                services.postgresql = {
                  inherit (cfg.postgresql) package;
                };
                services.clickhouse = {
                  inherit (cfg.clickhouse) package;
                };
              };
            }
          ];
        }
      )
      instances);

    systemd.tmpfiles.rules = flatten (
      mapAttrsToList (name: cfg: [
        "d '${cfg.plausible.stateDir}' - - - - -"
        "d '${cfg.clickhouse.stateDir}' - - - - -"
        "d '${cfg.postgresql.stateDir}' - - - - -"
      ])
      instances
    );
  };
}
