{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  inherit (pkgs.myLib) mkEndpointOpt;
in {
  options.myOpt.sleep-on-idle = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        sliceName = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sliceUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.sliceName}.slice";
          readOnly = true;
        };
        set-cgroup-parent = {
          systemd-services = mkOption {
            type = types.listOf types.singleLineStr;
          };
          oci-containers = mkOption {
            type = types.listOf types.singleLineStr;
          };
          nixos-containers = mkOption {
            type = types.listOf types.singleLineStr;
          };
        };
        endpoints = mkOption {
          default = {};
          type = types.attrsOf (types.submodule ({name, ...} @ endPointArgs: {
            options = {
              netns-id = mkOption {
                type = types.nullOr types.singleLineStr;
                default = null;
              };
              readyUnits = mkOption {
                type = types.listOf types.singleLineStr;
                default = [];
              };
              readiness-check =
                (mkEndpointOpt {
                  cfg = endPointArgs.config.readiness-check;
                  default-ip-socket = endPointArgs.config.origin.ip-socket or "";
                  ipv6-brackets = true;
                })
                // {
                  enable = mkOption {
                    type = types.bool;
                    default =
                      endPointArgs.config.readiness-check.path != null
                      || endPointArgs.config.readiness-check.ExecStart != [];
                    readOnly = true;
                  };
                  path = mkOption {
                    type = types.nullOr types.singleLineStr;
                    default = null;
                  };
                  sleep = mkOption {
                    type = types.singleLineStr;
                    default = "1";
                  };
                  ExecStart = mkOption {
                    type = types.listOf types.singleLineStr;
                    default = [];
                  };
                  name = mkOption {
                    type = types.singleLineStr;
                    default = "sleep-on-idle-readiness-${cfg.sliceName}-${endPointArgs.name}";
                    readOnly = true;
                  };
                };
              origin = mkEndpointOpt {
                cfg = endPointArgs.config.origin;
                ipv6-brackets = false; # proxyd dial target: no brackets
              };
              proxy =
                (mkEndpointOpt {
                  cfg = endPointArgs.config.proxy;
                  default-ip-socket = "/run/sleep-on-idle/${innerArgs.name}/${cfg.sliceName}-${endPointArgs.name}.sock";
                  ipv6-brackets = true; # ListenStream=: brackets required
                })
                // {
                  name = mkOption {
                    type = types.singleLineStr;
                    default = "sleep-on-idle-proxy-${cfg.sliceName}-${endPointArgs.name}";
                  };
                };
            };
            config.readyUnits = mkAfter (optional
              endPointArgs.config.readiness-check.enable
              "${endPointArgs.config.readiness-check.name}.service");
          }));
        };
        exit-idle-time = mkOption {
          type = types.int;
          default = 5 * 60;
        };
        TimeoutStartSec = mkOption {
          type = types.int;
          default = 30;
        };
        freezeName = mkOption {
          type = types.singleLineStr;
          default = "sleep-on-idle-freeze-${cfg.sliceName}";
          readOnly = true;
        };
        freezeUnit = mkOption {
          default = "${cfg.freezeName}.service";
          readOnly = true;
        };
      };
    }));
  };
}
