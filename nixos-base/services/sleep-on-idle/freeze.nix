{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (name: cfg: cfg.enable) config.myOpt.sleep-on-idle;
  systemctl = "${config.systemd.package}/bin/systemctl";
  readiness-services = cfg: unique (concatLists (mapAttrsToList
    (_: endpointCfg:
      map (removeSuffix ".service") (
        endpointCfg.readyUnits
        ++ (optional (
          endpointCfg.readiness-check.path != null
          || endpointCfg.readiness-check.ExecStart != []
        ) "${endpointCfg.readiness-check.name}.service")
      )
    )
    cfg.endpoints
  ));
in {
  config = mkIf (instances != {}) {
    systemd.services = mkMerge (mapAttrsToList (_: cfg: mkMerge [
      {
        ${cfg.freezeName} = {
          unitConfig.StopWhenUnneeded = true;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "-${systemctl} thaw ${cfg.sliceUnit}";
            ExecStop = "-${systemctl} freeze ${cfg.sliceUnit}";
          };
        };
      }
      (genAttrs (readiness-services cfg) (_: {
        serviceConfig.ExecStartPre = ["-${systemctl} thaw ${cfg.sliceUnit}"];
      }))
    ]) instances);
  };
}
