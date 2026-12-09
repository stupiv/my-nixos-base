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
    assertions = concatLists (mapAttrsToList (name: cfg:
      let
        helpdesk = cfg.frappe.apps.helpdesk or null;
        helpdeskEnabled = helpdesk != null && helpdesk.enable;
        redisPackage = cfg.modules.valkey.modules.services.redis.package;
        redisPackageName = redisPackage.pname or (getName redisPackage);
        redisPackageVersion = redisPackage.version or "0";
        minimumValkeyVersion = cfg.valkey-search.package.minimumValkeyVersion or null;
      in [
        {
          assertion = !helpdeskEnabled || builtins.match "^v16\\.[0-9]+\\.[0-9]+$" helpdesk.branch != null;
          message = "Helpdesk must use a v16.x.y version tag, for example v16.2.2.";
        }
        {
          assertion = !helpdeskEnabled || redisPackageName != "valkey" || minimumValkeyVersion != null;
          message = "The selected Valkey Search package must expose minimumValkeyVersion.";
        }
        {
          assertion = !helpdeskEnabled
            || (redisPackageName == "redis" && versionAtLeast redisPackageVersion "8.0")
            || (redisPackageName == "valkey" && minimumValkeyVersion != null
              && versionAtLeast redisPackageVersion minimumValkeyVersion);
          message = "Helpdesk requires Redis 8.0 or newer, or Valkey ${if minimumValkeyVersion == null then "the version required by the selected Valkey Search package" else minimumValkeyVersion} or newer; got ${redisPackageName} ${redisPackageVersion}.";
        }
      ]
    ) instances);

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.valkey.queue.stateDir}' 0700 root root - -"
        "Z '${cfg.valkey.queue.stateDir}' - root root - -"
        "d '${builtins.dirOf cfg.valkey.cache.socket-path}' 0711 root root - -"
        "d '${builtins.dirOf cfg.valkey.queue.socket-path}' 0711 root root - -"
      ])
      instances);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = {
          extraFlags = [
            "--bind=${builtins.dirOf cfg.valkey.cache.socket-path}:${cfg.valkey.cache.socketDir}:rootidmap"
            "--bind=${builtins.dirOf cfg.valkey.queue.socket-path}:${cfg.valkey.queue.socketDir}:rootidmap"
            "--bind=${cfg.valkey.queue.stateDir}:${cfg.valkey.queue.dataDir}:rootidmap"
          ];
        };
      })
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
        valkeyUnit = "container@${cfg.nixos-container.name}.service";
      in {
        ${outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName} = {
          requires = [valkeyUnit];
          after = [valkeyUnit];
        };
      })
      instances);

    myOpt.valkey = mkMerge (mapAttrsToList (name: cfg: {
        ${name} = mkMerge [
          cfg.modules.valkey
          {
            enable = true;
            inherit (cfg) sleep-on-idle-id;
            container.name = cfg.nixos-container.name;
            modules.services.redis.servers = {
              ${cfg.valkey.cache.serverName} = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "${cfg.valkey.cache.socketDir}/${builtins.baseNameOf cfg.valkey.cache.socket-path}";
                unixSocketPerm = 770;
                save = [];
                settings.loadmodule = optional cfg.valkey.cache.search.enable
                  "${cfg.valkey-search.package}/lib/libsearch.so";
              };
              ${cfg.valkey.queue.serverName} = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "${cfg.valkey.queue.socketDir}/${builtins.baseNameOf cfg.valkey.queue.socket-path}";
                unixSocketPerm = 770;
              };
            };
          }
        ];
      })
      instances);
  };
}
