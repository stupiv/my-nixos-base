{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.valkey;
in {
  options.myOpt.valkey = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({
      name,
      config,
      ...
    }: {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules.services.redis = mkOption {
          type = types.anything;
          default = {};
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          privateNetwork = true;
          config = {
            services.redis = mkMerge [
              cfg.modules.services.redis
              {
                package = mkDefault cfg.modules.services.redis.package;
              }
            ];
          };
        };
      })
      instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          set-cgroup-parent = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
