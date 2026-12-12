{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (name: cfg: cfg.enable) config.myOpt.sleep-on-idle;
  inherit (pkgs) writeShellScriptBin;
  systemd-socket-proxyd = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd";
  sleep = "${pkgs.coreutils}/bin/sleep";
  curl = getExe pkgs.curl;
  cgi-fcgi = getExe pkgs.fcgi;
in {
  config = mkIf (instances != {}) {
    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
      inherit (cfg) sliceName freezeUnit health-check exit-idle-time;
    in
      assert (health-check.ip-socket != null);
        (mkMerge (mapAttrsToList (_: endpointCfg: let
          inherit (endpointCfg) proxy origin;
          socketUnit = "${proxy.name}.socket";
          requires_and_after = [socketUnit freezeUnit] ++ (optionals (!cfg.workaround.no-proxy-ready-units) endpointCfg.readyUnits);
        in {
          ${proxy.name} = {
            requires = requires_and_after;
            after = requires_and_after;
            serviceConfig = {
              TimeoutStartSec = mkIf (!cfg.workaround.no-proxy-exec-start-pre) cfg.TimeoutStartSec;
              ExecStartPre = mkIf (!cfg.workaround.no-proxy-exec-start-pre) [
                (getExe (writeShellScriptBin "${sliceName}-health-check" ''
                  until ${
                    if (hasPrefix "/" health-check.ip-socket)
                    then
                      (
                        if (hasInfix "phpfpm" health-check.ip-socket)
                        then "${cgi-fcgi} -bind -connect ${health-check.ip-socket}"
                        else "${curl} -sf --unix-socket ${health-check.ip-socket} http://localhost${health-check.path}"
                      )
                    else "${curl} -sf ${health-check.ip-socket}${health-check.path}"
                  }; do ${sleep} ${health-check.sleep}; done
                ''))
              ];
              ExecStart = "${systemd-socket-proxyd} --exit-idle-time=${toString exit-idle-time} ${origin.ip-socket}";
            };
          };
        })
        cfg.endpoints)))
    instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg:
      (mkMerge (mapAttrsToList (_: endpointCfg: {
        ${endpointCfg.netns-id} = {
          set-network-namespace = {
            systemd-services = [endpointCfg.proxy.name];
            systemd-sockets = [endpointCfg.proxy.name];
          };
        };
      })
      (filterAttrs (_: endpointCfg: endpointCfg.netns-id != null) cfg.endpoints))))
    instances);
  };
}
