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
        ${cfg.squid-id} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            clients.${name}.modules.systemd-socket-proxyd = {
              inherit (cfg) netns-id sleep-on-idle-id;
              proxy.port = cfg.squid.proxy-port;
            };
            egress-restriction.fqdns = [
              (hostFromUrl cfg.pancake-url)
              (hostFromUrl cfg.frappe-url)
            ];
          }
        ];
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id} = {
          enable = true;
          ipv4.disable = false; # Can cfg.pancake-url be reached via IPv6 yet?
          public-egress = {
            ipv4.enable = false;
            ipv6.enable = false;
          };
          set-network-namespace = {
            systemd-services =
              (optional cfg.webhook.enable cfg.serviceName)
              ++ (optional cfg.repair.enable cfg.repairServiceName);
            systemd-sockets = [];
            oci-containers = [];
            nixos-containers = [];
          };
        };
      })
      instances);

    systemd.services = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.serviceName} = mkIf (cfg.webhook.enable) {
          requires = [cfg.squid-cfg.readyUnit];
          after = [cfg.squid-cfg.readyUnit];
        };
        ${cfg.repairServiceName} = mkIf (cfg.repair.enable) {
          requires = [cfg.squid-cfg.readyUnit];
          after = [cfg.squid-cfg.readyUnit];
        };
      })
      instances);
  };
}
