{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable && cfg.repair.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
in {
  systemd.timers = mkMerge (mapAttrsToList (_: cfg: {
      "${cfg.repairServiceName}" = {
        description = "Periodic Pancake to Frappe CRM v16 repair (${cfg.serviceName})";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnBootSec = cfg.repair.OnBootSec;
          OnUnitActiveSec = cfg.repair.OnUnitActiveSec;
          RandomizedDelaySec = cfg.repair.RandomizedDelaySec;
          Unit = cfg.repairServiceUnit;
        };
      };
    })
    instances);
}
