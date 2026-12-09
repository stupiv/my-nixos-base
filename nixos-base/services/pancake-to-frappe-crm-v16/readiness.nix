{ config, lib, pkgs, ... }:
with lib;
let
  enabled = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or { });
in
{
  systemd.services = mkMerge (mapAttrsToList (name: _:
    let
      instance = import ./instance.nix name;
    in
    {
      "${instance.serviceName}-ready" = {
        description = "Check Pancake to Frappe CRM v16 readiness (${instance.serviceName})";
        wantedBy = [ "multi-user.target" ];
        requires = [ "${instance.serviceName}.service" ];
        bindsTo = [ "${instance.serviceName}.service" ];
        after = [ "${instance.serviceName}.service" ];
        path = [ pkgs.curl ];
        serviceConfig = (import ./service-hardening.nix) // {
          Type = "oneshot";
          RemainAfterExit = true;
          User = instance.userName;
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
            instance.socketPath
            "--fail"
            "--silent"
            "--show-error"
            "http://localhost/healthz/readiness"
          ];
        };
      };
    }) enabled);
}
