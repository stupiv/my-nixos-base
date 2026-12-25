{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.frappe-v16-compose;
in {
  config = mkIf (instances != {}) {
    myOpt.proxy-compose =
      mapAttrs' (name: cfg: (nameValuePair cfg.proxy-compose-id (mkMerge [
        cfg.modules.proxy-compose
        {
          enable = true;
          inherit (cfg) sleep-on-idle-id;
          modules = {
            sleep-on-idle = {
              endpoints.default = {
                readiness-check.path = "/api/method/ping";
                inherit (cfg) netns-id;
                origin = {
                  host = "127.0.0.1";
                  port = 8080;
                };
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
      instances;
  };
}
