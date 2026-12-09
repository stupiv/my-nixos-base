{ config, lib, pkgs, inputs, utils, ... }:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  package = pkgs.callPackage ./package.nix { inherit (inputs) fenix; };
in {
  users.users = mkMerge (mapAttrsToList (_: cfg: {
    ${cfg.userName} = {
      isSystemUser = true;
      group = "caddy";
      home = cfg.stateDir;
    };
  }) instances);

  systemd.services = mkMerge (mapAttrsToList (name: cfg: let
    credentials = config.sops.secrets.${cfg.credentialKey}.path;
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
    ${cfg.serviceName} = {
      description = "Pancake to Frappe CRM v16 webhook sync (${cfg.serviceName})";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"] ++ optionals matrixEnabled ["${matrix.serviceName}.service"];
      wants = ["network-online.target"] ++ optionals matrixEnabled ["${matrix.serviceName}.service"];
      serviceConfig = (import ./service-hardening.nix) // {
        Type = "simple";
        User = cfg.userName;
        Group = "caddy";
        LoadCredential = ["credentials.json:${credentials}"]
          ++ optionals matrixEnabled ["matrix-totp-secret:${matrixTotpSecret}"];
        StateDirectory = "pancake-to-frappe-crm-v16/${name}";
        StateDirectoryMode = "0700";
        WorkingDirectory = cfg.stateDir;
        RuntimeDirectory = cfg.serviceName;
        RuntimeDirectoryMode = "0710";
        ExecStart = replaceStrings ["%%d"] ["%d"] (utils.escapeSystemdExecArgs (
          ["${package}/bin/pancake-to-frappe-crm-v16" "serve"] ++ args
        ));
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };
  }) instances);
}
