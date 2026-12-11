{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (_: cfg: cfg.enable) outerCfg.myOpt.plausible;
in {
  options.myOpt.plausible = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules.services.plausible = mkOption {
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
        credential-name.secret-keybase = mkOption {
          type = types.strMatching "^[A-Za-z0-9_.-]+$";
          default = "plausible-${name}-secret-keybase";
        };
        sops.secret-keybase = {
          key = mkOption {
            type = types.singleLineStr;
          };
          sopsFile = mkOption {
            type = types.path;
          };
        };
        package = mkOption {
          type = types.package;
        };
        baseUrl = mkOption {
          type = types.anything;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (_: cfg: [
        "d '${cfg.stateDir}' 0700 root root - -"
      ])
      instances);

    sops.secrets = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.sops.secret-keybase.key} = {inherit (cfg.sops.secret-keybase) sopsFile;};
      })
      instances);

    containers = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--bind=${cfg.stateDir}:/var/lib/private/plausible:rootidmap"
            "--load-credential=${cfg.credential-name.secret-keybase}:${outerCfg.sops.secrets.${cfg.sops.secret-keybase.key}.path}"
          ];
          config = {config, ...}: let
            innerCfg = config;
          in {
            assertions = [
              {assertion = innerCfg.systemd.services.plausible.serviceConfig.DynamicUser;}
            ];
            services.plausible = mkMerge [
              cfg.modules.services.plausible
              {
                enable = true;
                inherit (cfg) package;
                database.postgres.setup = mkDefault false;
                database.clickhouse.setup = mkDefault false;
                server = {
                  inherit (cfg) baseUrl;
                  secretKeybaseFile = "/run/credentials/@system/${cfg.credential-name.secret-keybase}";
                };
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
    }) (filterAttrs (_: cfg: cfg.netns-id != null) instances));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (_: cfg: {
      ${cfg.sleep-on-idle-id}.set-cgroup-parent = {
        nixos-containers = [cfg.container.name];
      };
    }) (filterAttrs (_: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
