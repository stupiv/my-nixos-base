{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable && (cfg.webhook.enable || cfg.repair.enable)) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  inherit (pkgs.myLib) hostFromUrl;
in {
  config = mkIf (instances != {}) {
    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.squid-id} = {
          enable = true;
          package = pkgs.squid;
          sleep-on-idle-id = "squid-${cfg.squid-id}";
          port = cfg.squid.http-port;
          clients.${name}.modules.systemd-socket-proxyd = {
            inherit (cfg) netns-id sleep-on-idle-id;
            proxy.port = cfg.squid.proxy-port;
          };
          egress-restriction.fqdns = unique (filter (host: host != null) [
            (hostFromUrl cfg.pancake-url)
            (hostFromUrl cfg.frappe-url)
          ]);
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id} = {
          enable = true;
          ipv4.disable = false;
          set-network-namespace = {
            systemd-services = (optional cfg.webhook.enable cfg.serviceName)
              ++ (optional cfg.repair.enable cfg.repairServiceName);
            systemd-sockets = [];
            oci-containers = [];
            nixos-containers = [];
          };
        };
      })
      instances);

    systemd.services = mkMerge (mapAttrsToList (_: cfg: let
        squid = config.myOpt.squid.${cfg.squid-id};
      in
        (optionalAttrs cfg.webhook.enable {
          ${cfg.serviceName} = {
            requires = [squid.readyUnit];
            after = [squid.readyUnit];
          };
        })
        // (optionalAttrs cfg.repair.enable {
          ${cfg.repairServiceName} = {
            requires = [squid.readyUnit];
            after = [squid.readyUnit];
            wants = ["network-online.target"];
          };
        })
      )
      instances);
  };
}
