{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (_: cfg: cfg.enable) outerCfg.myOpt.valkey;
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
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
      };
    }));
  };

  config = mkIf (enabled != {}) {
    containers = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.container.name} = {
          config = {config, ...}: let
            innerCfg = config;
          in {
            services.redis = mkMerge [
              cfg.modules.services.redis
              {
                vmOverCommit = false;
              }
            ];
            systemd.services = mkMerge (mapAttrsToList (serverName: _: {
                ${if serverName == "" then "redis" else "redis-${serverName}"}.serviceConfig = {
                  PrivateUsers = mkForce false;
                };
              })
              (filterAttrs (_: conf: conf.enable) innerCfg.services.redis.servers));
          };
        };
      })
      enabled);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id} = {
          set-network-namespace = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (_: cfg: cfg.netns-id != null) enabled));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.sleep-on-idle-id} = {
          set-cgroup-parent = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (_: cfg: cfg.sleep-on-idle-id != null) enabled));
  };
}
