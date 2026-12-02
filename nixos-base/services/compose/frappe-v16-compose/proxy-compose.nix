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
                "${pkgs.curl}/bin/curl --fail --silent --show-error --noproxy '*' --connect-timeout 3 --max-time 5 --output /dev/null ${escapeShellArg \"http://${outerCfg.myOpt.squid.${name}.unix-to-tcp.cfg.proxy.ip-socket}/squid-internal-mgr/info\"}";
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
