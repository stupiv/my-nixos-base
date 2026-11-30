{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (enabled != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.valkey.queue.stateDir}' 0700 root root - -"
        "Z '${cfg.valkey.queue.stateDir}' - root root - -"
        "d '${builtins.dirOf cfg.valkey.cache.socket-path}' 0711 root root - -"
        "d '${builtins.dirOf cfg.valkey.queue.socket-path}' 0711 root root - -"
      ])
      enabled);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
        configuratorServiceName = outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName;
        valkeyUnit = "container@${cfg.nixos-container.name}.service";
      in {
        ${configuratorServiceName} = {
          requires = [valkeyUnit];
          after = [valkeyUnit];
        };
      })
      enabled);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = {
          ephemeral = true;
          autoStart = false;
          privateUsers = "pick";
          privateNetwork = true;
          config.nixpkgs.pkgs = pkgs;
        };
      })
      enabled);

    myOpt.valkey = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.valkey
          {
            enable = true;
            inherit (cfg) sleep-on-idle-id;
            netns-id = null;
            container.name = cfg.nixos-container.name;
            shared-dir = cfg.valkey.stateDir;
            modules.services.redis.servers = {
              cache = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = cfg.valkey.cache.socket-path;
                unixSocketPerm = 770;
                save = [];
              };
              queue = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = cfg.valkey.queue.socket-path;
                unixSocketPerm = 770;
                settings.dir = cfg.valkey.queue.stateDir;
              };
            };
          }
        ];
      })
      enabled);
  };
}
