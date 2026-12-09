{ config, lib, ... }:
with lib;
let
  enabled = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or { });
in
{
  systemd.timers = mkMerge (mapAttrsToList (name: cfg:
    let
      instance = import ./instance.nix name;
    in
    {
      "${instance.serviceName}-repair" = {
        description = "Periodic Pancake to Frappe CRM v16 repair (${instance.serviceName})";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.repair-interval;
          Persistent = true;
          RandomizedDelaySec = "30s";
          Unit = "${instance.serviceName}-repair.service";
        };
      };
    }) enabled);
}
