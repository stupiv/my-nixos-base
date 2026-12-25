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
        postgresql-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.postgresql.${cfg.postgresql-id};
          readOnly = true;
        };
        sleep-on-idle-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id};
          readOnly = true;
        };
        readyUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.sleep-on-idle-cfg.endpoints.default.readiness-check.name}.service";
          readOnly = true;
          description = "Readiness unit that waits for PostgreSQL and checks Open WebUI's /ready endpoint.";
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

    myOpt.open-webui = mapAttrs' (name: cfg:
      let
        openWebuiCfg = cfg.modules.open-webui;
        openWebuiServiceCfg = openWebuiCfg.modules.services.open-webui or {};
        openWebuiSystemdServiceCfg = openWebuiCfg.modules.services.systemd.services.open-webui or {};
        databaseUrl = "postgresql+psycopg://open-webui@/open-webui?host=/run/postgresql";
      in
        nameValuePair cfg.open-webui-id (recursiveUpdate openWebuiCfg {
          enable = true;
          container.name = cfg.container.name;
          inherit (cfg) netns-id sleep-on-idle-id;
          modules.services.open-webui = recursiveUpdate openWebuiServiceCfg {
            environment = (openWebuiServiceCfg.environment or {}) // {
              DATABASE_URL = databaseUrl;
              DATABASE_MIGRATION_URL = databaseUrl;
            };
          };
          modules.services.systemd.services.open-webui = recursiveUpdate openWebuiSystemdServiceCfg {
            requires = unique ((openWebuiSystemdServiceCfg.requires or []) ++ ["postgresql-setup.service"]);
            after = unique ((openWebuiSystemdServiceCfg.after or []) ++ ["postgresql-setup.service"]);
          };
        })
    ) instances;

    myOpt.postgresql = mapAttrs' (name: cfg:
      let
        postgresqlCfg = cfg.modules.postgresql;
        postgresqlServiceCfg = postgresqlCfg.modules.services.postgresql or {};
        ensureUsers = postgresqlServiceCfg.ensureUsers or [];
        openWebuiUser = (foldl' (user: candidate:
          if candidate.name == "open-webui" then user // candidate else user
        ) {name = "open-webui";} ensureUsers) // {
          ensureDBOwnership = true;
        };
      in
        nameValuePair cfg.postgresql-id (recursiveUpdate postgresqlCfg {
          enable = true;
          container.name = cfg.container.name;
          netns-id = null;
          sleep-on-idle-id = null;
          modules.services.postgresql = recursiveUpdate postgresqlServiceCfg {
            ensureDatabases = unique ((postgresqlServiceCfg.ensureDatabases or []) ++ ["open-webui"]);
            ensureUsers = filter (user: user.name != "open-webui") ensureUsers ++ [openWebuiUser];
          };
        })
    ) instances;

    myOpt.proxy-compose = mapAttrs' (name: cfg:
      let
        proxyComposeCfg = cfg.modules.proxy-compose;
        sleepOnIdleCfg = proxyComposeCfg.modules.sleep-on-idle or {};
        defaultEndpoint = sleepOnIdleCfg.endpoints.default or {};
      in
        nameValuePair cfg.proxy-compose-id (recursiveUpdate proxyComposeCfg {
          enable = true;
          sleep-on-idle-id = cfg.sleep-on-idle-id;
          modules.sleep-on-idle.endpoints.default.readyUnits =
            unique ((defaultEndpoint.readyUnits or []) ++ [cfg.postgresql-cfg.readyUnit]);
        })
    ) instances;

    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
      ${removeSuffix ".service" cfg.readyUnit} = {
        requires = [cfg.postgresql-cfg.readyUnit cfg.sleep-on-idle-cfg.freezeUnit];
        after = [cfg.postgresql-cfg.readyUnit cfg.sleep-on-idle-cfg.freezeUnit];
      };
    }) instances);
  };
}
