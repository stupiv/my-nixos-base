{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.hermes-agent;
in {
  options.myOpt.hermes-agent = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        workaround = {
          fix-schedules = mkOption {
            type = types.bool;
          };
        };
        modules = {
          services.hermes-agent = mkOption {
            type = types.anything;
            default = {};
          };
          containers = mkOption {
            type = types.anything;
            default = {};
          };
          camofox-browser-oci = mkOption {
            type = types.anything;
            default = {};
          };
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        netns-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        camofox-browser-oci-id = mkOption {
          type = types.nullOr types.singleLineStr;
        };
        camofox-browser-oci-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.camofox-browser-oci.${cfg.camofox-browser-oci-id};
          readOnly = true;
        };
        container.name = mkOption {
          type = types.singleLineStr;
        };
        tools = {
          slides.enable = mkOption {
            type = types.bool;
            default = true;
          };
          camofox = {
            enable = mkOption {
              type = types.bool;
              default = cfg.camofox-browser-oci-id != null;
              readOnly = true;
            };
          };
          cdp = {
            enable = mkOption {
              type = types.bool;
              default = cfg.tools.cdp.package != null;
            };
            package = mkOption {
              type = types.nullOr types.package;
              default = null;
            };
          };
        };
        hermes-agent-cfg = mkOption {
          type = types.anything;
          default = outerCfg.containers.${cfg.container.name}.config.services.hermes-agent;
          readOnly = true;
        };
        host = mkOption {
          type = types.singleLineStr;
          default = cfg.hermes-agent-cfg.backend.host;
          readOnly = true;
        };
        port = mkOption {
          type = types.port;
          default = cfg.hermes-agent-cfg.backend.port;
          readOnly = true;
        };
        uid = mkOption {
          type = types.int;
        };
        gid = mkOption {
          type = types.int;
        };
        stateDir = mkOption {
          type = types.singleLineStr;
        };
        sops.envFile = {
          key = mkOption {
            type = types.singleLineStr;
          };
          sopsFile = mkOption {
            type = types.path;
          };
          path = mkOption {
            type = types.strMatching "^/run/.*[^/]$";
            default = outerCfg.sops.secrets.${cfg.sops.envFile.key}.path;
            readOnly = true;
          };
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    assertions = flatten (mapAttrsToList (name: cfg: [
        {
          assertion = !cfg.camofox-browser.enable || (cfg.netns-id == cfg.camofox-browser-oci-cfg.netns-id);
          message = "assertion = !cfg.camofox-browser.enable || (cfg.netns-id == cfg.camofox-browser-oci-cfg.netns-id);";
        }
      ])
      instances);

    sops.useTmpfs = true;
    sops.secrets = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sops.envFile.key} = {
          inherit (cfg.sops.envFile) sopsFile;
          restartUnits = ["container@${name}.service"];
        };
      })
      instances);

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.stateDir}' 0711 ${toString cfg.uid} ${toString cfg.gid} - -"
      ])
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.container.name} = mkMerge [
          cfg.modules.containers
          {
            autoStart = mkIf (cfg.workaround.fix-schedules) (mkForce true);
            extraFlags = [
              "--bind=${cfg.stateDir}:${cfg.stateDir}:idmap"
              "--bind-ro=${cfg.sops.envFile.path}:${cfg.sops.envFile.path}:rootidmap"
            ];
            config = {config, ...} @ containerArgs: let
              containerCfg = containerArgs.config;
            in {
              imports = [
                inputs.hermes-agent.nixosModules.default
              ];

              programs.nix-ld.enable = false;
              environment.systemPackages = cfg.hermes-agent-cfg.extraPackages;

              users.users.${cfg.hermes-agent-cfg.user}.uid = cfg.uid;
              users.groups.${cfg.hermes-agent-cfg.group}.gid = cfg.gid;
              services.hermes-agent = mkMerge [
                cfg.modules.services.hermes-agent
                (optionalAttrs (cfg.tools.camofox.enable) {
                  settings = {
                    browser.cloud_provider = "camofox";
                    plugins.enabled = ["camofox"];
                    browser.cdp_url = "";
                    browser.engine = "";
                    browser.executable_path = "";
                  };
                  environment = {
                    CAMOFOX_URL = cfg.camofox-browser-oci-cfg.url;
                  };
                })
                (optionalAttrs (cfg.tools.cdp.enable) {
                  settings = {
                    browser.cloud_provider = "local";
                    browser.cdp_url = "";
                    browser.executable_path = getExe cfg.cdp.package;
                    browser.user_data_dir = "";
                    browser.headed = false;
                    browser.engine = "";
                  };
                })
                (optionalAttrs (cfg.tools.slides.enable) {
                  settings = {
                    extraPackages = [
                      pkgs.libreoffice
                    ];
                    extraDependencyGroups = [
                      "documents"
                    ];
                  };
                })
                {
                  enable = true;
                  inherit (cfg) stateDir;
                  package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default;
                  environmentFiles = [cfg.sops.envFile.path];
                  backend = {
                    inherit (cfg.modules.services.hermes-agent.backend) port;
                    host = mkDefault "::1";
                    mode = mkDefault "serve";
                  };
                  addToSystemPackages = true;
                  settings = {
                    display.busy_input_mode = "steer";
                    tools.disabled_functions = [
                      "drive_preview"
                      "desktop_preview"
                    ];
                  };
                }
              ];
            };
          }
        ];
      })
      instances);

    myOpt.camofox-browser-oci = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.camofox-browser-oci-id} = mkMerge [
          cfg.modules.camofox-browser-oci
          {}
        ];
      })
      (filterAttrs (name: cfg: cfg.camofox-browser-oci-id != null) instances));

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = {
          set-network-namespace = {
            nixos-containers = [cfg.container.name];
          };
        };
      })
      (filterAttrs (name: cfg: cfg.netns-id != null) instances));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          set-cgroup-parent = {
            # nixos-containers = [cfg.container.name];
            nixos-containers = optional (!cfg.workaround.fix-schedules) cfg.container.name;
          };
        };
      })
      (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
  };
}
