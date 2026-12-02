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
    assertions = mapAttrsToList (name: cfg: {
      assertion = outerCfg.myOpt.squid.${name}.egress-restriction.fqdns != [];
      message = "myOpt.frappe-v16-compose.${name} requires at least one Squid egress FQDN for the website readiness check.";
    }) enabled;
    myOpt.proxy-compose =
      mapAttrs' (name: cfg: (nameValuePair cfg.proxy-compose-id (mkMerge [
        cfg.modules.proxy-compose
        {
          enable = true;
          inherit (cfg) sleep-on-idle-id;
          modules = {
            sleep-on-idle = {
              health-check.path = "/api/method/ping";
              health-check.commands = [
                outerCfg.myOpt.squid.${name}.health-check.command
              ];
              endpoints.default = {
                origin = {
                  host = "127.0.0.1";
                  port = 8080;
                };
                proxy = {inherit (cfg) netns-id;};
              };
              set-cgroup-parent.systemd-services = with cfg.frappe; [
                build.serviceName
              ];
              set-cgroup-parent.oci-containers = cfg.oci-containers;
              set-cgroup-parent.nixos-containers = [];
            };
          };
        }
      ])))
      enabled;
  };
}
