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
            description = "Options merged into this instance's myOpt.open-webui configuration.";
          };
          postgresql = mkOption {
            type = types.anything;
            default = {};
            description = "Options merged into this instance's myOpt.postgresql configuration.";
          };
          proxy-compose = mkOption {
            type = types.anything;
            default = {};
            description = "Options merged into this instance's myOpt.proxy-compose configuration.";
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = "open-webui-${name}";
          description = "Shared NixOS container for Open WebUI and PostgreSQL.";
          example = "open-webui-study";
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
      };
    }));
  };

  config = mkIf (instances != {}) {
    assertions = concatLists (mapAttrsToList (name: cfg: [
      {
        assertion = all (otherCfg: cfg.container.name != otherCfg.container.name) (attrValues (removeAttrs instances [name]));
        message = "myOpt.open-webui-compose.${name}.container.name must be unique across Open WebUI Compose instances.";
      }
    ]) instances);

    myOpt.open-webui = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.open-webui-id} = recursiveUpdate cfg.modules.open-webui {
        enable = true;
        container.name = cfg.container.name;
        inherit (cfg) netns-id sleep-on-idle-id;
        modules.services.open-webui.environment = {
          DATABASE_URL = "postgresql+psycopg://open-webui@/open-webui?host=/run/postgresql";
          DATABASE_MIGRATION_URL = "postgresql+psycopg://open-webui@/open-webui?host=/run/postgresql";
        };
      };
    }) instances);

    myOpt.postgresql = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.postgresql-id} = recursiveUpdate cfg.modules.postgresql {
        enable = true;
        container.name = cfg.container.name;
        netns-id = null;
        sleep-on-idle-id = null;
        modules.services.postgresql = {
          ensureDatabases = unique ((cfg.modules.postgresql.modules.services.postgresql.ensureDatabases or []) ++ ["open-webui"]);
          ensureUsers = let
            ensureUsers = cfg.modules.postgresql.modules.services.postgresql.ensureUsers or [];
          in
            filter (user: user.name != "open-webui") ensureUsers ++ [
              ((foldl' (user: candidate:
                if candidate.name == "open-webui" then user // candidate else user
              ) {name = "open-webui";} ensureUsers) // {
                ensureDBOwnership = true;
              })
            ];
        };
      };
    }) instances);

    myOpt.proxy-compose = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.proxy-compose-id} = recursiveUpdate cfg.modules.proxy-compose {
        enable = true;
        sleep-on-idle-id = cfg.sleep-on-idle-id;
        modules.sleep-on-idle.endpoints.default.readyUnits = unique (
          (cfg.modules.proxy-compose.modules.sleep-on-idle.endpoints.default.readyUnits or [])
          ++ [outerCfg.myOpt.postgresql.${cfg.postgresql-id}.readyUnit]
        );
      };
    }) instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.container.name}.config.systemd.services.open-webui = {
        requires = ["postgresql-setup.service"];
        after = ["postgresql-setup.service"];
      };
    }) instances);
  };
}
