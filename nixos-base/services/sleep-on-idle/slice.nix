{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (name: cfg: cfg.enable) config.myOpt.sleep-on-idle;
in {
  config = mkIf (instances != {}) {
    systemd.slices =
      mapAttrs' (name: cfg: (nameValuePair cfg.sliceName {}))
      instances;
  };
}
