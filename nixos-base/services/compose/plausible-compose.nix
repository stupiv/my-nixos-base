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
          postgresql = mkOption {
            type = types.anything;
            default = {};
          };
          clickhouse = mkOption {
            type = types.anything;
            default = {};
          };
          plausible = mkOption {
            type = types.anything;
            default = {};
          };
        };
        secret-credential-name = mkOption {
          type = types.strMatching "^[A-Za-z0-9_.-]+$";
          default = "plausible-${name}-secret-key-base";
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
          type = types.nullOr types.singleLineStr;
          default = null;
          readOnly = true;
        };
        socketPath = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          default = "/run/${name}/plausible/plausible.sock";
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
      };
    }));
  };

  config = {
    myOpt.proxy-compose = mkMerge (mapAttrsToList (
        name: cfg: {
          ${cfg.proxy-compose-id} = mkMerge [
            cfg.modules.proxy-compose
            {
              enable = true;
              inherit (cfg) sleep-on-idle-id;
              modules.sleep-on-idle = {
                health-check.path = "/api/system/health/ready";
                endpoints.default.origin.ip-socket = cfg.socketPath;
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
              privateNetwork = true;
              privateUsers = "pick";
              config.nixpkgs.pkgs = pkgs;
              extraFlags = [
                "--bind=${builtins.dirOf cfg.socketPath}:${builtins.dirOf cfg.socketPath}:idmap"
                "--load-credential=${cfg.secret-credential-name}:${outerCfg.sops.secrets.${cfg.secretKeybaseFile-key}.path}"
              ];
            }
            {
              config = {config, ...}: let
                innerCfg = config;
              in {
                imports = [../systemd-socket-proxyd.nix];
                myOpt.systemd-socket-proxyd."plausible-${name}" = {
                  origin = {
                    host = innerCfg.services.plausible.server.listenAddress;
                    port = innerCfg.services.plausible.server.port;
                    serviceName = "plausible";
                  };
                  proxy.ip-socket = cfg.socketPath;
                };
                assertions = [
                  {assertion = innerCfg.systemd.services.plausible.serviceConfig.DynamicUser;} # because we are bind mounting at /var/lib/private/plausible
                ];

              };
            }
          ];
        }
      )
      instances);

    myOpt.plausible = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      {
        enable = true;
        container.name = cfg.container.name;
        stateDir = cfg.plausible.stateDir;
        inherit (cfg) sleep-on-idle-id netns-id;
        modules.services.plausible = recursiveUpdate cfg.modules.plausible {
          enable = true;
          package = cfg.plausible.package;
          database = {
            postgres.setup = true;
            clickhouse.setup = true;
          };
          server = {
            baseUrl = "https://${cfg.proxy-compose.hostname}/";
            secretKeybaseFile = "/run/credentials/@system/${cfg.secret-credential-name}";
          };
        };
      }
    ])) instances;

    myOpt.postgresql = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      cfg.modules.postgresql
      {
        enable = true;
        container.name = cfg.container.name;
        stateDir = cfg.postgresql.stateDir;
        inherit (cfg) sleep-on-idle-id netns-id;
        modules.services.postgresql = {
          package = cfg.postgresql.package;
          settings.port = 5432;
        };
      }
    ])) instances;

    myOpt.clickhouse = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      cfg.modules.clickhouse
      {
        enable = true;
        container.name = cfg.container.name;
        stateDir = cfg.clickhouse.stateDir;
        inherit (cfg) sleep-on-idle-id netns-id;
        modules.services.clickhouse.package = cfg.clickhouse.package;
      }
    ])) instances;

    systemd.tmpfiles.rules = flatten (mapAttrsToList (_: cfg: [
      "d '${builtins.dirOf cfg.socketPath}' 0711 root root - -"
    ]) instances);
  };
}
