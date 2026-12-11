{ config, lib, pkgs, ... }:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable && cfg.webhook.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
in {
  systemd.services = mkMerge (mapAttrsToList (_: cfg: let
    endpoint = config.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id}.endpoints.default;
    check = pkgs.writeShellScript "${cfg.webhookReadinessServiceName}" ''
      set -eu
      ${getExe pkgs.curl} --retry 30 --retry-connrefused --retry-all-errors --retry-delay 1 --max-time 2 --unix-socket ${escapeShellArg endpoint.proxy.ip-socket} --fail --silent --show-error http://localhost/healthz/readiness
      status="$(${getExe pkgs.curl} --noproxy '*' --retry 30 --retry-connrefused --retry-all-errors --retry-delay 1 --max-time 10 --silent --show-error --output /dev/null --write-out '%{http_code}' --request POST --header 'Content-Type: application/json' --data '{}' https://${cfg.modules.proxy-compose.hostname}/webhook)"
      test "$status" = 403
    '';
  in {
    "${cfg.webhookReadinessServiceName}" = {
      description = "Check Pancake to Frappe CRM v16 webhook readiness (${cfg.serviceName})";
      wantedBy = ["multi-user.target"];
      requires = [cfg.serviceUnit];
      bindsTo = [cfg.serviceUnit];
      wants = ["network-online.target"];
      after = ["network-online.target" cfg.serviceUnit];
      serviceConfig = (import ./service-hardening.nix) // {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "root";
        ExecStart = check;
      };
    };
  }) instances);
}
