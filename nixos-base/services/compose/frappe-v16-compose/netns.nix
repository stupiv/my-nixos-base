{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (enabled != {}) {
    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = mkMerge [
          cfg.modules.netns
          {
            enable = true;
            # enable = !cfg.workaround.no-squid;
            set-network-namespace = {
              oci-containers = cfg.oci-containers;
              systemd-services = ["frappe-${name}-squid-health-check"];
              nixos-containers = [];
            };
          }
        ];
      })
      enabled);
  };
}
