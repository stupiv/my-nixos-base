{ config, lib, pkgs, inputs, ... }:
with lib;
let
  enabled = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or { });
  package = pkgs.callPackage ./package.nix { inherit (inputs) fenix; };
in
{
  users.users = mkMerge (mapAttrsToList (name: _: let
    instance = import ./instance.nix name;
  in {
    ${instance.userName} = {
      isSystemUser = true;
      group = "caddy";
      home = instance.stateDir;
    };
  }) enabled);

  systemd.services = mkMerge (mapAttrsToList (name: cfg:
    let
      instance = import ./instance.nix name;
      credentials = config.sops.secrets.${instance.credentialKey}.path;
      args = import ./service-args.nix cfg instance;
    in
    {
      ${instance.serviceName} = {
        description = "Pancake to Frappe CRM v16 webhook sync (${instance.serviceName})";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = [ pkgs.curl pkgs.jq ];
        serviceConfig = (import ./service-hardening.nix) // {
          Type = "simple";
          User = instance.userName;
          Group = "caddy";
          LoadCredential = [ "credentials.json:${credentials}" ];
          StateDirectory = "pancake-to-frappe-crm-v16/${name}";
          StateDirectoryMode = "0700";
          WorkingDirectory = instance.stateDir;
          RuntimeDirectory = instance.serviceName;
          RuntimeDirectoryMode = "0710";
          ExecStart = replaceStrings [ "%%d" ] [ "%d" ] (utils.escapeSystemdExecArgs (
            [ "${package}/bin/pancake-to-frappe-crm-v16" "serve" ] ++ args
          ));
          Restart = "on-failure";
          RestartSec = "5s";
        };
      };
    }) enabled);
}
