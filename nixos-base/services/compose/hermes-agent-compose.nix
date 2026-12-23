{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.hermes-agent-compose;
in {
  options.myOpt.hermes-agent-compose = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...}: {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules = {
          sleep-on-idle = mkOption {
            type = types.anything;
          };
          hermes-agent = mkOption {
            type = types.anything;
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sopsFile = mkOption {
          type = types.anything;
        };
        sops = mkOption {
          default = {};
          type = types.attrsOf types.anything;
        };
        uid = mkOption {
          type = types.int;
        };
        gid = mkOption {
          type = types.int;
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        netns-id = mkOption {
          type = types.anything;
          default = null;
        };
        hermes-agent-id = mkOption {
          type = types.anything;
          default = name;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = mkMerge [
          cfg.modules.sleep-on-idle
          {
            enable = true;
            endpoints.default = {
              readiness-check.path = "/api/health";
              netns-id = cfg.netns-id;
              origin = {
                inherit (outerCfg.myOpt.hermes-agent.${cfg.hermes-agent-id}) host port;
              };
            };
          }
        ];
      })
      instances);

    myOpt.hermes-agent = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.hermes-agent-id} = mkMerge [
          cfg.modules.hermes-agent
          {
            enable = true;
            inherit (cfg) sleep-on-idle-id netns-id uid gid;
            sops = recursiveUpdate {envFile.sopsFile = cfg.sopsFile;} cfg.sops;
            container = {
              inherit (cfg.container) name;
            };
            sops.envFile = {inherit (cfg) sopsFile;};
          }
        ];
      })
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          ephemeral = true;
          autoStart = false;
          privateUsers = "pick";
          privateNetwork = false;
          config.nixpkgs.pkgs = pkgs;
        };
      })
      instances);
  };
}
