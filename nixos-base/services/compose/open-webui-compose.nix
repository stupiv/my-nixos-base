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
          netns = mkOption {
            default = {};
            type = types.anything;
          };
          squid = mkOption {
            default = {};
            type = types.anything;
          };
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        squid-id = mkOption {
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
        squid.proxy-port = mkOption {
          type = types.port;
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
          }
        ];
      })
      instances);

    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.squid-id} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            clients.${name}.modules.systemd-socket-proxyd = {
              inherit (cfg) netns-id sleep-on-idle-id;
              proxy.port = cfg.squid.proxy-port;
            };
            egress-restriction.fqdns = [
              "huggingface.co" # See https://huggingface.co/docs/hub/models-downloading
              ".hf.co" # See https://huggingface.co/docs/hub/models-downloading
            ];
          }
        ];
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = mkMerge [
          cfg.modules.netns
          {
            enable = true;
            public-egress.ipv4.enable = false;
            public-egress.ipv6.enable = false;
            set-network-namespace = {
              systemd-services = [];
              systemd-sockets = [];
              oci-containers = [];
              nixos-containers = [cfg.container.name];
            };
          }
        ];
      })
      instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: let
        open-webui-cfg = outerCfg.myOpt.open-webui.${cfg.open-webui-id};
      in {
        ${cfg.sleep-on-idle-id} = {
          enable = true;
          endpoints.default = {
            inherit (cfg) netns-id;
            readiness-check.path = "/ready";
            origin.ip-socket = "${open-webui-cfg.in-container.host}:${toString open-webui-cfg.in-container.port}";
          };
          set-cgroup-parent.nixos-containers = [cfg.container.name];
        };
      })
      instances);
  };
}
