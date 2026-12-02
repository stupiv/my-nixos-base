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
    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.squid
          {
            enable = true;
            health-check.enable = true;
            # enable = !cfg.workaround.no-squid;
            inherit (cfg) netns-id sleep-on-idle-id;
          }
        ];
      })
      enabled);
  };
}
