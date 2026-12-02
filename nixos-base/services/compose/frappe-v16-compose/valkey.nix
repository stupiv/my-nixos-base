{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
  isSemanticVersion = version: version != null && builtins.match "^v?[0-9]+\\.[0-9]+\\.[0-9]+$" version != null;
in {
  config = mkIf (enabled != {}) {
    assertions = concatLists (mapAttrsToList (name: cfg:
      let
        helpdesk = cfg.frappe.apps.helpdesk or null;
        helpdeskEnabled = helpdesk != null && helpdesk.enable;
        helpdeskVersion =
          if !helpdeskEnabled
          then null
          else if helpdesk.version != null
          then removePrefix "v" helpdesk.version
          else if isSemanticVersion helpdesk.branch
          then removePrefix "v" helpdesk.branch
          else null;
        redisPackage = cfg.modules.valkey.modules.services.redis.package or pkgs.redis;
        redisPackageName = redisPackage.pname or (getName redisPackage);
        redisPackageVersion = redisPackage.version or "unknown";
        searchModuleVersion =
          if cfg.valkey.cache.search.version == null
          then null
          else removePrefix "v" cfg.valkey.cache.search.version;
        displayHelpdeskVersion = if helpdeskVersion == null then "unknown" else helpdeskVersion;
        hasRedisSearch =
          redisPackageName == "redis"
          && isSemanticVersion redisPackageVersion
          && versionAtLeast redisPackageVersion "8.0.0";
        hasValkeySearch =
          redisPackageName == "valkey"
          && cfg.valkey.cache.search.module != null
          && searchModuleVersion != null
          && isSemanticVersion redisPackageVersion
          && isSemanticVersion searchModuleVersion
          && versionAtLeast searchModuleVersion "1.2.0"
          && versionOlder searchModuleVersion "1.4.0"
          && (
            (versionAtLeast searchModuleVersion "1.3.0" && versionAtLeast redisPackageVersion "9.1.0")
            || (versionOlder searchModuleVersion "1.3.0" && versionAtLeast redisPackageVersion "9.0.1")
          );
      in [
        {
          assertion = !helpdeskEnabled || helpdeskVersion != null;
          message = "Set frappe.apps.helpdesk.version when its branch is not an exact version tag.";
        }
        {
          assertion = !helpdeskEnabled || hasRedisSearch || hasValkeySearch;
          message = "Frappe Helpdesk ${displayHelpdeskVersion} requires Redis Search. Use Redis 8.0 or newer, or Valkey 9.0.1 or newer with a compatible Valkey Search module loaded through valkey.cache.search.module (Search 1.2.x requires Valkey 9.0.1+; Search 1.3.x requires Valkey 9.1.0+).";
        }
        {
          assertion = redisPackageName == "valkey" || (cfg.valkey.cache.search.module == null && searchModuleVersion == null);
          message = "valkey.cache.search.module and valkey.cache.search.version apply only when the configured cache server package is Valkey.";
        }
        {
          assertion = (cfg.valkey.cache.search.module == null) == (searchModuleVersion == null);
          message = "Set both valkey.cache.search.module and valkey.cache.search.version, and ensure the version matches the module binary.";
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

    containers = mkMerge (mapAttrsToList (name: cfg: let
        cacheSocketDir = "/run/redis-${cfg.valkey.cache.serverName}";
        queueSocketDir = "/run/redis-${cfg.valkey.queue.serverName}";
        queueDataDir = "/var/lib/redis-${cfg.valkey.queue.serverName}";
      in {
        ${cfg.nixos-container.name} = {
          extraFlags = [
            "--bind=${builtins.dirOf cfg.valkey.cache.socket-path}:${cacheSocketDir}:rootidmap"
            "--bind=${builtins.dirOf cfg.valkey.queue.socket-path}:${queueSocketDir}:rootidmap"
            "--bind=${cfg.valkey.queue.stateDir}:${queueDataDir}:rootidmap"
          ];
        };
      })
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

    myOpt.valkey = mkMerge (mapAttrsToList (name: cfg: let
        cacheServerName = cfg.valkey.cache.serverName;
        queueServerName = cfg.valkey.queue.serverName;
        redisPackage = cfg.modules.valkey.modules.services.redis.package or pkgs.redis;
        redisPackageName = redisPackage.pname or (getName redisPackage);
        cacheSocketDir = "/run/redis-${cacheServerName}";
        queueSocketDir = "/run/redis-${queueServerName}";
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
                unixSocket = "${cacheSocketDir}/${builtins.baseNameOf cfg.valkey.cache.socket-path}";
                unixSocketPerm = 770;
                save = [];
                settings.loadmodule = optional
                  (redisPackageName == "valkey" && cfg.valkey.cache.search.module != null)
                  cfg.valkey.cache.search.module;
              };
              ${queueServerName} = {
                enable = true;
                user = "root";
                group = "root";
                port = 0;
                unixSocket = "${queueSocketDir}/${builtins.baseNameOf cfg.valkey.queue.socket-path}";
                unixSocketPerm = 770;
              };
            };
          }
        ];
      })
      enabled);
  };
}
