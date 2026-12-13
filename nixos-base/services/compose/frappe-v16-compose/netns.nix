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
    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.netns-id} = mkMerge [
          cfg.modules.netns
          {
            enable = true;
            public-egress = {
              ipv4.enable = false;
              ipv6.enable = false;
            };
            set-network-namespace = {
              oci-containers = cfg.oci-containers;
              systemd-services = [];
              nixos-containers = [];
            };
          }
        ];
      })
      instances);
  };
}
