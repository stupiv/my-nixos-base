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
            || (redisPackageName == "valkey" && minimumValkeyVersion == null)
            || (redisPackageName == "redis" && versionAtLeast redisPackageVersion "8.0")
            || (redisPackageName == "valkey" && minimumValkeyVersion != null
              && versionAtLeast redisPackageVersion minimumValkeyVersion);
          message = "Helpdesk requires Redis 8.0 or newer, or Valkey ${if minimumValkeyVersion == null then "the version required by the selected Valkey Search package" else minimumValkeyVersion} or newer; got ${redisPackageName} ${redisPackageVersion}.";
        }
      ]
    ) enabled);

    systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
        "d '${cfg.valkey.queue.stateDir}' 0700 root root - -"
        "Z '${cfg.valkey.queue.stateDir}' - root root - -"
        "d '${builtins.dirOf cfg.valkey.cache.socket-path}' 0711 root root - -"
        "d '${builtins.dirOf cfg.valkey.queue.socket-path}' 0711 root root - -"
      ])
      enabled);

    containers = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.nixos-container.name} = {
          extraFlags = [
            "--bind=${builtins.dirOf cfg.valkey.cache.socket-path}:/run/redis-${cfg.valkey.cache.serverName}:rootidmap"
            "--bind=${builtins.dirOf cfg.valkey.queue.socket-path}:/run/redis-${cfg.valkey.queue.serverName}:rootidmap"
            "--bind=${cfg.valkey.queue.stateDir}:/var/lib/redis-${cfg.valkey.queue.serverName}:rootidmap"
          ];
        };
      })
      enabled);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
        valkeyUnit = "container@${cfg.nixos-container.name}.service";
      in {
        ${outerCfg.virtualisation.oci-containers.containers.${cfg.frappe.configurator.containerName}.serviceName} = {
          requires = [valkeyUnit];
          after = [valkeyUnit];
        };
      })
      enabled);

    myOpt.valkey = mkMerge (mapAttrsToList (name: cfg: let
        cacheServerName = cfg.valkey.cache.serverName;
        queueServerName = cfg.valkey.queue.serverName;
      in {
        ${name} = mkMerge [
          cfg.modules.valkey
          {
            enable = true;
            inherit (cfg) sleep-on-idle-id;
            container.name = cfg.nixos-container.name;
            modules.services.redis.servers = {
              ${cacheServerName} = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "/run/redis-${cacheServerName}/${builtins.baseNameOf cfg.valkey.cache.socket-path}";
                unixSocketPerm = 770;
                save = [];
                settings.loadmodule = optional cfg.valkey.cache.search.enable
                  "${cfg.valkey-search.package}/lib/libsearch.so";
              };
              ${queueServerName} = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "/run/redis-${queueServerName}/${builtins.baseNameOf cfg.valkey.queue.socket-path}";
                unixSocketPerm = 770;
              };
            };
          }
        ];
      })
      enabled);
  };
}
