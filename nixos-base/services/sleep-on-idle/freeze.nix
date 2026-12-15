{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (name: cfg: cfg.enable) config.myOpt.sleep-on-idle;
  systemctl = "${config.systemd.package}/bin/systemctl";
in {
  config = mkIf (instances != {}) {
    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.freezeName} = {
        before = unique (concatLists (mapAttrsToList
          (_: endpointCfg:
            endpointCfg.readyUnits
            ++ (optional (
              endpointCfg.readiness-check.path != null
              || endpointCfg.readiness-check.ExecStart != []
            ) "${endpointCfg.readiness-check.name}.service")
          )
          cfg.endpoints
        ));
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "-${systemctl} thaw ${cfg.sliceUnit}";
          ExecStop = "-${systemctl} freeze ${cfg.sliceUnit}";
        };
      };
    }) instances);
  };
}
