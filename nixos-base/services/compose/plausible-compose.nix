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
              };
            }
          ];
        }
      )
      instances);

    myOpt.plausible = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      cfg.modules.plausible
      {
        enable = true;
        container.name = cfg.container.name;
        inherit (cfg) sleep-on-idle-id netns-id;
        hostname = cfg.proxy-compose.hostname;
        secret-credential-name = cfg.secret-credential-name;
        database.postgres.setup = true;
        database.clickhouse.setup = true;
      }
    ])) instances;

    myOpt.postgresql = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      cfg.modules.postgresql
      {
        enable = true;
        container.name = cfg.container.name;
        inherit (cfg) sleep-on-idle-id netns-id;
      }
    ])) instances;

    myOpt.clickhouse = mapAttrs' (name: cfg: nameValuePair name (mkMerge [
      cfg.modules.clickhouse
      {
        enable = true;
        container.name = cfg.container.name;
        inherit (cfg) sleep-on-idle-id netns-id;
      }
    ])) instances;

    systemd.tmpfiles.rules = flatten (mapAttrsToList (_: cfg: [
      "d '${builtins.dirOf cfg.socketPath}' 0711 root root - -"
    ]) instances);
  };
}
