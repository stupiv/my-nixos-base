{ config, lib, pkgs, utils, ... }:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
in {
  systemd.services = mkMerge (mapAttrsToList (_: cfg: {
    "${cfg.serviceName}-ready" = {
      description = "Check Pancake to Frappe CRM v16 readiness (${cfg.serviceName})";
      wantedBy = ["multi-user.target"];
      requires = ["${cfg.serviceName}.service"];
      bindsTo = ["${cfg.serviceName}.service"];
      after = ["${cfg.serviceName}.service"];
      path = [pkgs.curl];
      serviceConfig = (import ./service-hardening.nix) // {
        Type = "oneshot";
        RemainAfterExit = true;
        User = cfg.userName;
        Group = "caddy";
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
          "--unix-socket"
          cfg.socketPath
          "--fail"
          "--silent"
          "--show-error"
          "http://localhost/healthz/readiness"
        ];
      };
    };
  }) instances);
}
