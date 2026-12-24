{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  socketDirComponent = "([^/.][^/]*|\\.[^./][^/]*|\\.\\.[^/][^/]*)";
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
        socketDir = mkOption {
          type = types.addCheck
            (types.strMatching "^/run/(${socketDirComponent}/)*${socketDirComponent}$")
            (value: !(hasInfix "\n" value));
          default = "/run/postgresql-${name}";
          readOnly = true;
          description = "Host-side runtime directory bind-mounted at /run/postgresql in the container.";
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
    assertions = concatLists (mapAttrsToList (name: cfg:
      let
        otherInstances = removeAttrs instances [name];
      in [
        {
          assertion = all (otherCfg: cfg.container.name != otherCfg.container.name) (attrValues otherInstances);
          message = "myOpt.postgresql.${name}.container.name must be unique across PostgreSQL instances.";
        }
        {
          assertion = all (otherCfg: cfg.readyServiceName != otherCfg.readyServiceName) (attrValues otherInstances);
          message = "myOpt.postgresql.${name}.readyServiceName must be unique across PostgreSQL instances.";
        }
        {
          assertion =
            cfg.socketDir != cfg.stateDir
            && all (otherCfg:
              cfg.socketDir != otherCfg.socketDir
              && cfg.socketDir != otherCfg.stateDir
              && cfg.stateDir != otherCfg.socketDir
              && cfg.stateDir != otherCfg.stateDir
            ) (attrValues otherInstances);
          message = "myOpt.postgresql.${name}.socketDir and stateDir must not collide with any PostgreSQL instance directory.";
        }
      ]
    ) instances);

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: let
        inherit (outerCfg.ids) uids gids;
      in [
        "d '${cfg.stateDir}' 0700 ${toString uids.postgres} ${toString gids.postgres} - -"
        "d '${cfg.socketDir}' 0711 ${toString uids.postgres} ${toString gids.postgres} - -"
      ])
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.readyServiceName} = {
          requires = ["container@${cfg.container.name}.service"];
          after = ["container@${cfg.container.name}.service"];
          path = [pkgs.coreutils];
          serviceConfig = {
            User = toString outerCfg.ids.uids.postgres;
            Group = toString outerCfg.ids.gids.postgres;
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "75s";
          };
          script = ''
            start=$SECONDS
            until ${cfg.package}/bin/pg_isready \
              --quiet \
              --timeout=1 \
              --username=postgres \
              --host=${escapeShellArg cfg.socketDir} \
              --port=${toString cfg.port}; do
              if (( SECONDS - start >= 60 )); then
                echo "PostgreSQL in container ${cfg.container.name} did not become ready via its Unix socket in ${cfg.socketDir}." >&2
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
            "--bind=${cfg.socketDir}:/run/postgresql:idmap"
          ];
          config = {config, ...} @ containerArgs: let
            containerCfg = containerArgs.config;
          in {
            assertions = [
              {
                assertion = (containerCfg.systemd.services.postgresql.serviceConfig.RuntimeDirectory or null) == "postgresql";
                message = "myOpt.postgresql.${name} requires systemd.services.postgresql.serviceConfig.RuntimeDirectory to be 'postgresql'.";
              }
              {
                assertion =
                  !(containerCfg.services.postgresql.settings ? unix_socket_directories)
                  || containerCfg.services.postgresql.settings.unix_socket_directories == "/run/postgresql";
                message = "myOpt.postgresql.${name} requires services.postgresql.settings.unix_socket_directories to be unset or '/run/postgresql'.";
              }
            ];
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
