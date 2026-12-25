{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.open-webui;
in {
  options.myOpt.open-webui = mkOption {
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
          services.open-webui = mkOption {
            default = {};
            type = types.anything;
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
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
        in-container.serviceName = mkOption {
          type = types.singleLineStr;
          default = "open-webui";
          readOnly = true;
        };
        in-container.host = mkOption {
          type = types.singleLineStr;
          default = "::1";
        };
        in-container.port = mkOption {
          type = types.port;
        };
      };
    }));
  };

  config = mkIf (instances != {}) (mkMerge [
    {
      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            privateUsers = mkForce "no";
          };
        })
        instances);
    } # See https://github.com/systemd/systemd/pull/41838
    {
      systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
          "d '${cfg.stateDir}' 0700 root root - -"
        ])
        instances);

      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            ephemeral = true;
            autoStart = false;
            privateUsers = "pick";
            privateNetwork = false;
            extraFlags = [
              "--bind=${cfg.stateDir}:/var/lib/private/${cfg.in-container.StateDirectory}:rootidmap"
            ];
            config = {config, ...}: {
              nixpkgs.pkgs = pkgs;
              assertions = [
                {
                  assertion = config.systemd.services.${cfg.in-container.serviceName}.serviceConfig.DynamicUser == true;
                  message = "the open-webui unit's DynamicUser must be true because stateDir is bind-mounted to /var/lib/private/${cfg.in-container.StateDirectory}";
                }
                {
                  assertion = cfg.in-container.StateDirectory == config.systemd.services.${cfg.in-container.serviceName}.serviceConfig.StateDirectory;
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
                  inherit (cfg.in-container) host port;
                }
              ];
            };
          };
        })
        instances);
    }
  ]);
}
