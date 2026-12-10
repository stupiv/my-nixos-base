{ config, lib, ... }:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
in {
  systemd.timers = mkMerge (mapAttrsToList (_: cfg: let
    repairServiceName = removeSuffix ".service" cfg.repairServiceUnit;
  in {
    "${repairServiceName}" = {
      description = "Periodic Pancake to Frappe CRM v16 repair (${cfg.serviceName})";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = cfg.repair-interval;
        Persistent = true;
        RandomizedDelaySec = "30s";
        Unit = cfg.repairServiceUnit;
      };
    };
  }) instances);
}
