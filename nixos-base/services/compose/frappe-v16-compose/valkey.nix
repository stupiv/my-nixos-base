{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (_: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
  # services.redis per-server directories inside the instance NixOS container.
  cache-runtime-dir = "/run/redis-cache";
  queue-runtime-dir = "/run/redis-queue";
  queue-state-dir = "/var/lib/redis-queue";
in {
  config = mkIf (enabled != {}) {
    systemd.tmpfiles.rules = flatten (mapAttrsToList (_: cfg: [
        "d '${cfg.valkey.queue.stateDir}' 0700 root root - -"
        "Z '${cfg.valkey.queue.stateDir}' - root root - -"
        "d '${builtins.dirOf cfg.valkey.cache.socket-path}' 0711 root root - -"
        "d '${builtins.dirOf cfg.valkey.queue.socket-path}' 0711 root root - -"
      ])
      enabled);

    systemd.services = mkMerge (mapAttrsToList (_: cfg: let
        configuratorServiceName = outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName;
        valkeyUnit = "container@${cfg.nixos-container.name}.service";
      in {
        ${configuratorServiceName} = {
          requires = [valkeyUnit];
          after = [valkeyUnit];
        };
      })
      enabled);

    containers = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.nixos-container.name} = {
          ephemeral = true;
          autoStart = false;
          privateUsers = "pick";
          privateNetwork = true;
          config.nixpkgs.pkgs = pkgs;
          extraFlags = [
            "--bind=${builtins.dirOf cfg.valkey.cache.socket-path}:${cache-runtime-dir}:rootidmap"
            "--bind=${builtins.dirOf cfg.valkey.queue.socket-path}:${queue-runtime-dir}:rootidmap"
            "--bind=${cfg.valkey.queue.stateDir}:${queue-state-dir}:rootidmap"
          ];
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
            modules.services.redis.servers = {
              cache = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "${cache-runtime-dir}/${builtins.baseNameOf cfg.valkey.cache.socket-path}";
                unixSocketPerm = 770;
                save = [];
              };
              queue = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "${queue-runtime-dir}/${builtins.baseNameOf cfg.valkey.queue.socket-path}";
                unixSocketPerm = 770;
              };
            };
          }
        ];
      })
      enabled);
  };
}
