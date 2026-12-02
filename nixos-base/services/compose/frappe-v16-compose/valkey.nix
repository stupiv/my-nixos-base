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
        helpdeskVersion =
          if helpdesk == null then null
          else if helpdesk.version != null then helpdesk.version
          else helpdesk.branch;
        compatibleSearchPackage =
          (redisPackageName == "redis" && versionAtLeast redisPackageVersion "8.0")
          || (redisPackageName == "valkey" && versionAtLeast redisPackageVersion "9.1");
      in [
        {
          assertion = !helpdeskEnabled || builtins.match "^v(1|16)\\.[0-9]+\\.[0-9]+$" helpdeskVersion != null;
          message = "Helpdesk must use a v1.x.y legacy tag or a v16.x.y version tag; set frappe.apps.helpdesk.version when using a moving branch.";
        }
        {
          assertion = !helpdeskEnabled || compatibleSearchPackage;
          message = "Helpdesk requires Redis 8.0 or newer, or Valkey 9.1.0 or newer; got ${redisPackageName} ${redisPackageVersion}.";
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
                settings.loadmodule = optional cfg.valkey.cache.search.enable
                  "${pkgs.myPkgs.valkey-search-v1_3}/lib/libsearch.so";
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
