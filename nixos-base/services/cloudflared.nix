{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.cloudflared;
  dnscrypt-cfg = outerCfg.myOpt.dnscrypt;
in {
  options.myOpt.cloudflared = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        autoStart = mkOption {
          type = types.bool;
          default = true;
        };
        tunnel-id = mkOption {
          type = types.singleLineStr;
        };
        sops.credential = {
          key = mkOption {
            type = types.singleLineStr;
            default = cfg.tunnel-id;
          };
          sopsFile = mkOption {
            type = types.path;
          };
        };
        tunnelCfg = mkOption {
          type = types.anything;
          default = {};
        };
      };
    }));
  };
  config = mkIf (instances != {}) {
    assertions = [
      {
        assertion = dnscrypt-cfg.enable;
        message = "Sorry, we haven't implemented the logic without dnscrypt-proxy yet.";
      }
    ];
    services.cloudflared.enable = true;

    sops.secrets =
      mapAttrs' (name: cfg: (nameValuePair cfg.sops.credential.key {
        inherit (cfg.sops.credential) sopsFile;
      }))
      instances;

    services.cloudflared.tunnels =
      mapAttrs' (name: cfg: (nameValuePair cfg.tunnel-id (mkMerge [
        cfg.tunnelCfg
        {
          inherit (cfg.tunnelCfg) ingress;
          edgeIPVersion =
            if (config.myOpt.dnscrypt.ipv6.disable)
            then "4"
            else "6";
          credentialsFile = config.sops.secrets.${cfg.sops.credential.key}.path;
          default = "http_status:404";
        }
      ])))
      instances;

    systemd.services =
      mapAttrs' (name: cfg: (nameValuePair "cloudflared-tunnel-${cfg.tunnel-id}" {
        wantedBy = mkIf (!cfg.autoStart) (mkForce []);
        requires = [dnscrypt-cfg.readyUnit];
        after = [dnscrypt-cfg.readyUnit];
        unitConfig = {
          StartLimitIntervalSec = "10";
          StartLimitBurst = "5";
        };
        serviceConfig = {
          Restart = "on-failure";
          RestartMaxDelaySec = "5min";
          RestartSteps = "10";
          RestartSec = "1";
        };
      }))
      instances;
  };
}
