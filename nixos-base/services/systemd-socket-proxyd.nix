{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.systemd-socket-proxyd;
  netnsEnabled = filterAttrs (name: cfg: cfg.netns-id != null) instances;
  inherit (pkgs.myLib) mkEndpointOpt;
in {
  imports = [
    ../common/myLib/mkEndpointOpt.nix
    ./netns.nix
  ];
  options.myOpt.systemd-socket-proxyd = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        origin =
          mkEndpointOpt {
            cfg = cfg.origin;
            ipv6-brackets = false; # proxyd dial target: no brackets
          }
          // {
            serviceName = mkOption {
              type = types.singleLineStr;
            };
          };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
        };
        proxy =
          mkEndpointOpt {
            cfg = cfg.proxy;
            ipv6-brackets = true; # ListenStream=: brackets required
          }
          // {
            serviceName = mkOption {
              type = types.singleLineStr;
              default = name;
            };
          };
      };
    }));
  };
  config = mkIf (instances != {}) {
    systemd.sockets = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.proxy.serviceName} = {
          wantedBy = ["sockets.target"];
          listenStreams = [cfg.proxy.ip-socket];
        };
      })
      instances);
    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
        originUnit = "${cfg.origin.serviceName}.service";
        socketUnit = "${cfg.proxy.serviceName}.socket";
        systemd-socket-proxyd = "${outerCfg.systemd.package}/lib/systemd/systemd-socket-proxyd";
      in {
        ${cfg.proxy.serviceName} = {
          requires = [socketUnit originUnit];
          after = [socketUnit originUnit];
          serviceConfig.ExecStart = utils.escapeSystemdExecArgs [
            systemd-socket-proxyd
            cfg.origin.ip-socket
          ];
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id}.set-network-namespace = {
          systemd-services = [cfg.proxy.serviceName];
          systemd-sockets = [cfg.proxy.serviceName];
        };
      })
      netnsEnabled);
  };
}
