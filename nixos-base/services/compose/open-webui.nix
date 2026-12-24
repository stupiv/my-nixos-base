{
  config,
  lib,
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
          open-webui = mkOption {
            type = types.anything;
            default = {};
            description = "Options merged into the myOpt.open-webui instance; provide its package, state directory, ports, and Squid configuration here.";
          };
          postgresql = mkOption {
            type = types.anything;
            default = {};
            description = "Options merged into the myOpt.postgresql instance; provide its package, state directory, and port here.";
          };
          proxy-compose = mkOption {
            type = types.anything;
            default = {};
            description = "Options merged into the myOpt.proxy-compose instance that publishes Open WebUI.";
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = "open-webui-${name}";
        };
        open-webui-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        postgresql-id = mkOption {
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
        postgresql-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.postgresql.${cfg.postgresql-id};
          readOnly = true;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    myOpt.open-webui = mapAttrs' (name: cfg:
      nameValuePair cfg.open-webui-id (recursiveUpdate
        (recursiveUpdate {
          modules.services.open-webui.environment.DATABASE_URL =
            "postgresql://open-webui@/open-webui?host=/run/postgresql";
        } cfg.modules.open-webui)
        {
          enable = true;
          container.name = cfg.container.name;
          inherit (cfg) netns-id sleep-on-idle-id;
        })
    ) instances;

    myOpt.postgresql = mapAttrs' (name: cfg:
      let
        serviceCfg = cfg.modules.postgresql.modules.services.postgresql or {};
      in
        nameValuePair cfg.postgresql-id (recursiveUpdate cfg.modules.postgresql {
          enable = true;
          container.name = cfg.container.name;
          netns-id = null;
          sleep-on-idle-id = null;
          modules.services.postgresql = {
            ensureDatabases = unique ((serviceCfg.ensureDatabases or []) ++ ["open-webui"]);
            ensureUsers = (serviceCfg.ensureUsers or []) ++ [
              {
                name = "open-webui";
                ensureDBOwnership = true;
              }
            ];
          };
        })
    ) instances;

    myOpt.proxy-compose = mapAttrs' (name: cfg:
      let
        sleepOnIdleCfg = cfg.modules.proxy-compose.modules.sleep-on-idle or {};
        defaultEndpoint = sleepOnIdleCfg.endpoints.default or {};
      in
        nameValuePair cfg.proxy-compose-id (recursiveUpdate cfg.modules.proxy-compose {
          enable = true;
          sleep-on-idle-id = cfg.sleep-on-idle-id;
          modules.sleep-on-idle.endpoints.default.readyUnits =
            unique ((defaultEndpoint.readyUnits or []) ++ [cfg.postgresql-cfg.readyUnit]);
        })
    ) instances;
  };
}
