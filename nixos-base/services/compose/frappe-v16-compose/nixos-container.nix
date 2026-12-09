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
  config = mkIf (instances != {}) {
    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = {
          ephemeral = true;
          autoStart = false;
          privateUsers = "pick";
          privateNetwork = true;
          config.nixpkgs.pkgs = pkgs;
        };
      })
      instances);
  };
}
