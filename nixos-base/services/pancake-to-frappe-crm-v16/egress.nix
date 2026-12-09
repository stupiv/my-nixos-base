{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  hostFromUrl = url:
    let
      match = builtins.match "^https://([A-Za-z0-9.-]+)(/.*)?$" url;
    in
      if match == null then null else builtins.elemAt match 0;
in {
  config = mkIf (instances != {}) {
    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.serviceName} = {
        enable = true;
        package = pkgs.squid;
        netns-id = cfg.serviceName;
        sleep-on-idle-id = cfg.serviceName;
        tcp-to-unix.origin.port = cfg.squid.http-port;
        unix-to-tcp.proxy.port = cfg.squid.proxy-port;
        egress-restriction.fqdns = unique (filter (host: host != null) [
          (hostFromUrl cfg.pancake-url)
          (hostFromUrl cfg.frappe-url)
        ]);
      };
    }) instances);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
      ${cfg.serviceName} = {
        enable = true;
        ipv4.disable = false;
        set-network-namespace = {
          systemd-services = [
            cfg.serviceName
            "${cfg.serviceName}-repair"
          ];
          systemd-sockets = [];
          oci-containers = [];
          nixos-containers = [];
        };
      };
    }) instances);

    systemd.services = mkMerge (mapAttrsToList (_: cfg: let
      squid = config.myOpt.squid.${cfg.serviceName};
      healthCheckUnit = "${squid.health-check.serviceName}.service";
    in {
      ${cfg.serviceName} = {
        requires = [healthCheckUnit];
        after = [healthCheckUnit];
      };
      "${cfg.serviceName}-repair" = {
        requires = [healthCheckUnit];
        after = [healthCheckUnit];
        wants = ["network-online.target"];
      };
    }) instances);
  };
}
