{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.clickhouse;
in {
  options.myOpt.clickhouse = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules.services.clickhouse = mkOption {
          type = types.anything;
          default = {};
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        stateDir = mkOption {
          type = types.singleLineStr;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        package = mkOption {
          type = types.package;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (_: cfg: let
        inherit (outerCfg.ids) uids gids;
      in [
        "d '${cfg.stateDir}' 0700 ${toString uids.clickhouse} ${toString gids.clickhouse} - -"
      ])
      instances);

    containers = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--bind=${cfg.stateDir}:/var/lib/clickhouse:idmap"
          ];
          config = {...}: {
            services.clickhouse = mkMerge [
              cfg.modules.services.clickhouse
              {
                enable = true;
                inherit (cfg) package;
              }
            ];
          };
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id}.set-network-namespace = {
          nixos-containers = [cfg.container.name];
        };
      })
      (filterAttrs (_: cfg: cfg.netns-id != null) instances));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.sleep-on-idle-id}.set-cgroup-parent = {
          nixos-containers = [cfg.container.name];
        };
      })
      (filterAttrs (_: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
