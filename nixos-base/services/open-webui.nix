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
    type = types.attrsOf (types.submodule ({name, config, ...}: let
      cfg = config;
    in {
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
          default = "open-webui-${name}";
        };
        squid-id = mkOption {
          type = types.singleLineStr;
          default = "open-webui-${name}";
        };
        squid.package = mkOption {
          type = types.package;
        };
        squid.port = mkOption {
          type = types.port;
        };
        squid.proxy-port = mkOption {
          type = types.port;
        };
        squid.unix-socket = mkOption {
          type = types.strMatching "^/run/[^/]+/.*[^/]$";
          default = "/run/squid/${cfg.squid-id}/${cfg.squid-id}.sock";
        };
        squid.readyUnit = mkOption {
          type = types.singleLineStr;
          default = "squid-readiness-check-${cfg.squid-id}.service";
          readOnly = true;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
        };
        unix-socket = mkOption {
          type = types.strMatching "^/run/.+/[^/]+\\.sock$";
          default = "/run/${name}/open-webui/open-webui.sock";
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
        in-container.port = mkOption {
          type = types.port;
        };
        sleep-on-idle-proxy.port = mkOption {
          type = types.port;
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.stateDir}' 0700 root root - -"
        "d '${builtins.dirOf cfg.unix-socket}' 0711 root root - -"
      ])
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = {
          ephemeral = true;
          autoStart = false;
          privateUsers = "pick";
          privateNetwork = true;
          extraFlags = [
            "--bind=${builtins.dirOf cfg.unix-socket}:${builtins.dirOf cfg.unix-socket}:rootidmap"
            "--bind=${cfg.stateDir}:/var/lib/private/${cfg.in-container.StateDirectory}:rootidmap"
            "--bind=${builtins.dirOf cfg.squid.unix-socket}:${builtins.dirOf cfg.squid.unix-socket}:rootidmap"
          ];
          config = {config, ...}: {
            imports = [
              ./systemd-socket-proxyd.nix
            ];
            nixpkgs.pkgs = pkgs;
            myOpt.systemd-socket-proxyd."open-webui-proxy-${name}" = {
              origin = {
                inherit (config.services.open-webui) host port;
                inherit (cfg.in-container) serviceName;
              };
              proxy.ip-socket = cfg.unix-socket;
            };
            systemd.sockets.open-webui-squid-proxy = {
              wantedBy = ["sockets.target"];
              listenStreams = ["127.0.0.1:${toString cfg.squid.proxy-port}"];
            };
            systemd.services.open-webui-squid-proxy = {
              requires = ["open-webui-squid-proxy.socket"];
              after = ["open-webui-squid-proxy.socket"];
              serviceConfig.ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd ${cfg.squid.unix-socket}";
            };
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
                inherit (cfg.in-container) port;
                environment = {
                  HTTP_PROXY = "http://127.0.0.1:${toString cfg.squid.proxy-port}";
                  HTTPS_PROXY = "http://127.0.0.1:${toString cfg.squid.proxy-port}";
                  NO_PROXY = "localhost,127.0.0.1,::1";
                };
              }
            ];
          };
        };
      })
      instances);

    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.squid-id} = {
          inherit (cfg.squid) package port;
          egress-restriction.fqdns = [
            "huggingface.co" # See https://huggingface.co/docs/hub/models-downloading
            ".hf.co" # See https://huggingface.co/docs/hub/models-downloading
          ];
        };
      })
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
        "container@${cfg.container.name}" = {
          requires = [cfg.squid.readyUnit];
          after = [cfg.squid.readyUnit];
        };
      })
      instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          endpoints.default = {
            readiness-check.path = "/ready";
            origin.ip-socket = cfg.unix-socket;
            proxy.port = cfg.sleep-on-idle-proxy.port;
          };
          set-cgroup-parent.nixos-containers = [cfg.container.name];
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
