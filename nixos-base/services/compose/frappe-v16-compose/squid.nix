{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (_: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (enabled != {}) {
    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            inherit (cfg) netns-id sleep-on-idle-id;
          }
        ];
      })
      (filterAttrs (_: cfg: cfg.squid.enable) enabled));
  };
}
