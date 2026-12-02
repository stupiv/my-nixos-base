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
        displayHelpdeskVersion = if helpdeskVersion == null then "unknown" else helpdeskVersion;
        helpdeskUsesRedisSearch = helpdeskVersion != null && versionAtLeast helpdeskVersion "1.4.0";
      in [
        {
          assertion = !helpdeskEnabled || helpdeskVersion != null;
          message = "Frappe Helpdesk requires a semantic version when its source branch is not a version tag.";
        }
        {
          assertion = !helpdeskUsesRedisSearch || (redisPackageName == "redis" && versionAtLeast redisPackageVersion "8.0");
          message = "Frappe Helpdesk ${displayHelpdeskVersion} requires RediSearch; configure Redis 8.0 or newer for the cache server (current package: ${redisPackageName} ${redisPackageVersion}).";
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
