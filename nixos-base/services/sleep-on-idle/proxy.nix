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
    systemd.services = concatMapAttrs (name: cfg: let
      inherit (cfg) sliceName freezeUnit health-check exit-idle-time;
    in
      assert (health-check.ip-socket != null);
        (mapAttrs' (_: endpointCfg: let
          inherit (endpointCfg) proxy origin;
          socketUnit = "${proxy.name}.socket";
        in (nameValuePair proxy.name (mkMerge [
          {
            requires = [socketUnit freezeUnit];
            after = [socketUnit freezeUnit];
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
          }
          (mkIf (!cfg.workaround.no-proxy-ready-unit) {
            requires = [endpointCfg.readyUnit];
            after = [endpointCfg.readyUnit];
          })
        ]))))
        cfg.endpoints)
    instances;

    myOpt.netns = concatMapAttrs (name: cfg:
      (mapAttrs' (_: endpointCfg: (nameValuePair endpointCfg.netns-id {
        set-network-namespace = {
          systemd-services = [endpointCfg.proxy.name];
          systemd-sockets = [endpointCfg.proxy.name];
        };
      })))
      (filterAttrs (_: endpointCfg: endpointCfg.netns-id != null) cfg.endpoints))
    instances;
  };
}
