{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.open-webui-compose;
in {
  options.myOpt.open-webui-compose = mkOption {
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
          open-webui = mkOption {
            type = types.anything;
            default = {};
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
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
        open-webui-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    myOpt.proxy-compose = mapAttrs' (name: cfg:
      nameValuePair cfg.proxy-compose-id (mkMerge [
        cfg.modules.proxy-compose
        {
          enable = true;
          inherit (cfg) sleep-on-idle-id;
        }
      ]))
    instances;

    myOpt.open-webui = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.open-webui-id} = mkMerge [
          cfg.modules.open-webui
          {
            enable = true;
            container.name = cfg.container.name;
            inherit (cfg) sleep-on-idle-id netns-id;
          }
        ];
      })
      instances);
  };
}
