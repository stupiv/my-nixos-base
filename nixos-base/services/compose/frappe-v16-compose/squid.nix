{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (instances != {}) {
    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            sleep-on-idle-id = mkDefault "squid-${name}";
            clients.default.modules.systemd-socket-proxyd = {
              inherit (cfg) netns-id sleep-on-idle-id;
            };
            egress-restriction.fqdns = optionals cfg.allow-egress.exchange-rate [
              "api.frankfurter.app"
              "cdn.jsdelivr.net"
              ".currency-api.pages.dev"
            ];
          }
        ];
      })
      instances);
  };
}
