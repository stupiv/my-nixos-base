{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.open-webui;
in {
  options.myOpt.open-webui = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...}: {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules.services.open-webui = mkOption {
          default = {};
          type = types.anything;
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
        };
        package = mkOption {
          type = types.package;
        };
        stateDir = mkOption {
          type = types.singleLineStr;
        };
        in-container.StateDirectory = mkOption {
          type = types.singleLineStr;
          default = "open-webui";
          readOnly = true;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = mapAttrsToList (name: cfg: "d '${cfg.stateDir}' 0700 root root - -") instances;

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          extraFlags = [
            "--bind=${cfg.stateDir}:/var/lib/private/${cfg.in-container.StateDirectory}:rootidmap"
          ];
          config = {config, ...}: {
            assertions = [
              {
                assertion = config.systemd.services.open-webui.serviceConfig.DynamicUser == true;
                message = "the open-webui unit's DynamicUser must be true because stateDir is bind-mounted to /var/lib/private/${cfg.in-container.StateDirectory}";
              }
              {
                assertion = cfg.in-container.StateDirectory == config.systemd.services.open-webui.serviceConfig.StateDirectory;
                message = "myOpt.open-webui.${name}.in-container.StateDirectory must equal the open-webui unit's StateDirectory";
              }
              {
                assertion = config.services.open-webui.stateDir == "/var/lib/${cfg.in-container.StateDirectory}";
                message = "services.open-webui.stateDir must be /var/lib/${cfg.in-container.StateDirectory}";
              }
            ];
            services.open-webui = mkMerge [
              cfg.modules.services.open-webui
              {
                enable = true;
                inherit (cfg) package;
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
