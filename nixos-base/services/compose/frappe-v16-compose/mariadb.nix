{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (enabled != {}) {
    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = {
          privateNetwork = true;
        };
      })
      enabled);

    myOpt.mariadb = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = mkMerge [
          cfg.modules.mariadb
          {
            container.name = cfg.nixos-container.name;
            modules.services.mysql.settings.mysqld = {
              "skip-networking" = true;
              "character-set-server" = "utf8mb4";
              "collation-server" = "utf8mb4_unicode_ci";
              "skip-character-set-client-handshake" = true;
            };
          }
        ];
      })
      enabled);
  };
}
