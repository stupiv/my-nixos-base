{ config, lib, pkgs, inputs, ... }:
with lib;
let
  enabled = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or { });
  package = pkgs.callPackage ./package.nix { inherit (inputs) fenix; };
in
{
  systemd.services = mkMerge (mapAttrsToList (name: cfg:
    let
      instance = import ./instance.nix name;
      credentials = config.sops.secrets.${instance.credentialKey}.path;
      args = import ./service-args.nix cfg instance;
    in
    {
      "${instance.serviceName}-repair" = {
        description = "Repair Pancake to Frappe CRM v16 synchronization (${instance.serviceName})";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = [ pkgs.curl pkgs.jq ];
        serviceConfig = (import ./service-hardening.nix) // {
          Type = "oneshot";
          User = instance.userName;
          Group = "caddy";
          LoadCredential = [ "credentials.json:${credentials}" ];
          StateDirectory = "pancake-to-frappe-crm-v16/${name}";
          StateDirectoryMode = "0700";
          WorkingDirectory = instance.stateDir;
          ExecStart = replaceStrings [ "%%d" ] [ "%d" ] (utils.escapeSystemdExecArgs (
            [ "${package}/bin/pancake-to-frappe-crm-v16" "repair" ] ++ args
          ));
        };
      };
    }) enabled);
}
