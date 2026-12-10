{
  config,
  lib,
  pkgs,
  inputs,
  utils,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  package = pkgs.callPackage ./package.nix {inherit (inputs) fenix;};
in {
  systemd.services = mkMerge (mapAttrsToList (name: cfg: let
      credentialPaths = {
        pancake-page-id = config.sops.secrets.${cfg.sops.credentials.pancake-page-id.key}.path;
        pancake-page-access-token = config.sops.secrets.${cfg.sops.credentials.pancake-page-access-token.key}.path;
        frappe-api-key = config.sops.secrets.${cfg.sops.credentials.frappe-api-key.key}.path;
        frappe-api-secret = config.sops.secrets.${cfg.sops.credentials.frappe-api-secret.key}.path;
        webhook-secret = config.sops.secrets.${cfg.sops.credentials.webhook-secret.key}.path;
      };
      matrix = config.myOpt.message-to-matrix.${cfg.message-to-matrix-id} or null;
      matrixEnabled = matrix != null && matrix.enable;
      matrixSocketPath =
        if matrixEnabled
        then config.myOpt.sleep-on-idle.${matrix.sleep-on-idle-id}.endpoints.default.proxy.ip-socket
        else "/run/unconfigured-message-to-matrix.sock";
      matrixTotpSecret =
        if matrixEnabled
        then config.sops.secrets.${matrix.sops.totp-secret-key}.path
        else "/dev/null";
      args = import ./service-args.nix cfg name matrixSocketPath;
    in {
      "${cfg.repairServiceName}" = {
        description = "Repair Pancake to Frappe CRM v16 synchronization (${cfg.serviceName})";
        after = ["network-online.target"] ++ optionals matrixEnabled [matrix.serviceUnit];
        wants = ["network-online.target"] ++ optionals matrixEnabled [matrix.serviceUnit];
        serviceConfig =
          (import ./service-hardening.nix)
          // {
            Type = "oneshot";
            User = cfg.userName;
            DynamicUser = true;
            LoadCredential = [
              "${cfg.systemd-credential-names.pancake-page-id}:${credentialPaths.pancake-page-id}"
              "${cfg.systemd-credential-names.pancake-page-access-token}:${credentialPaths.pancake-page-access-token}"
              "${cfg.systemd-credential-names.frappe-api-key}:${credentialPaths.frappe-api-key}"
              "${cfg.systemd-credential-names.frappe-api-secret}:${credentialPaths.frappe-api-secret}"
              "${cfg.systemd-credential-names.webhook-secret}:${credentialPaths.webhook-secret}"
            ] ++ optionals matrixEnabled [
              "${cfg.systemd-credential-names.matrix-totp-secret}:${matrixTotpSecret}"
            ];
            StateDirectory = "pancake-to-frappe-crm-v16/${name}";
            StateDirectoryMode = "0700";
            WorkingDirectory = cfg.stateDir;
            ExecStart = replaceStrings ["%%d"] ["%d"] (utils.escapeSystemdExecArgs (
              ["${package}/bin/pancake-to-frappe-crm-v16" "repair"] ++ args
            ));
          };
      };
    })
    instances);
}
