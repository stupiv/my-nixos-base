{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.postgresql;
in {
  options.myOpt.postgresql = mkOption {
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
          services.postgresql = mkOption {
            default = {};
            type = types.anything;
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        readyServiceName = mkOption {
          type = types.singleLineStr;
          default = "postgresql-ready-${name}";
        };
        readyUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.readyServiceName}.service";
          readOnly = true;
        };
        stateDir = mkOption {
          type = types.singleLineStr;
        };
        port = mkOption {
          type = types.port;
        };
        package = mkOption {
          type = types.package;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: let
        inherit (outerCfg.ids) uids gids;
      in [
        "d '${cfg.stateDir}' 0700 ${toString uids.postgres} ${toString gids.postgres} - -"
      ])
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.readyServiceName} = {
          requires = ["container@${cfg.container.name}.service"];
          after = ["container@${cfg.container.name}.service"];
          path = [pkgs.coreutils];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "75s";
          };
          script = ''
            start=$SECONDS
            until ${cfg.package}/bin/pg_isready --quiet --timeout=1 --host=127.0.0.1 --port=${toString cfg.port}; do
              if (( SECONDS - start >= 60 )); then
                echo "PostgreSQL in container ${cfg.container.name} did not become ready on port ${toString cfg.port}." >&2
                exit 1
              fi
              sleep 1
            done
          '';
        };
      })
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--bind=${cfg.stateDir}:${cfg.stateDir}:idmap"
          ];
          config = {...}: {
            services.postgresql = mkMerge [
              cfg.modules.services.postgresql
              {
                enable = true;
                inherit (cfg) package;
                dataDir = cfg.stateDir;
                settings = {inherit (cfg) port;};
              }
            ];
          };
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id}.set-network-namespace = {
          systemd-services = [cfg.readyServiceName];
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
