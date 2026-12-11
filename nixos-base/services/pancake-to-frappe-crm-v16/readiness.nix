{ config, lib, pkgs, utils, ... }:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
in {
  systemd.services = mkMerge (mapAttrsToList (_: cfg: {
    "${cfg.readyServiceName}" = {
      description = "Check Pancake to Frappe CRM v16 readiness (${cfg.serviceName})";
      wantedBy = ["multi-user.target"];
      requires = [cfg.serviceUnit];
      bindsTo = [cfg.serviceUnit];
      wants = ["network-online.target" cfg.serviceUnit];
      after = ["network-online.target" cfg.serviceUnit];
      path = [pkgs.curl];
      serviceConfig = (import ./service-hardening.nix) // {
        Type = "oneshot";
        RemainAfterExit = true;
        User = cfg.userName;
        DynamicUser = true;
        ExecStart = utils.escapeSystemdExecArgs [
          "${pkgs.curl}/bin/curl"
          "--retry"
          "30"
          "--retry-connrefused"
          "--retry-all-errors"
          "--retry-delay"
          "1"
          "--max-time"
          "2"
          "--fail"
          "--silent"
          "--show-error"
          "https://${cfg.modules.proxy-compose.hostname}/healthz/readiness"
        ];
      };
    };
  }) instances);
}
