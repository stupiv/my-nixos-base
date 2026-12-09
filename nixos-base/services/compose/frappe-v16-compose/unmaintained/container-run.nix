{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  environment.systemPackages = flatten (mapAttrsToList (name: cfg: [
      (pkgs.writeShellApplication {
        name = cfg.frappe.runner;
        runtimeInputs = with pkgs; [podman coreutils];
        text =
          ''
            CONTAINER=${escapeShellArg cfg.frappe.backend.containerName}
          ''
          + builtins.readFile ./container-run.sh;
      })
    ])
    instances);
}
