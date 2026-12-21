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
  has-readiness-check = endpointCfg:
    endpointCfg.readiness-check.path
    != null
    || endpointCfg.readiness-check.ExecStart != [];
  readiness-check-command = endpointCfg: let
    readiness-check = endpointCfg.readiness-check;
  in
    optional (readiness-check.path != null) (getExe (writeShellScriptBin readiness-check.name ''
      until ${
        if (hasPrefix "/" readiness-check.ip-socket)
        then
          (
            if (hasInfix "phpfpm" readiness-check.ip-socket)
            then "${cgi-fcgi} -bind -connect ${readiness-check.ip-socket}"
            else "${curl} -sf --unix-socket ${readiness-check.ip-socket} http://localhost${readiness-check.path}"
          )
        else "${curl} -sf ${readiness-check.ip-socket}${readiness-check.path}"
      }; do ${sleep} ${readiness-check.sleep}; done
    ''));
in {
  config = mkIf (instances != {}) {
    assertions = concatLists (mapAttrsToList (
        name: cfg:
          mapAttrsToList (endpointName: endpointCfg: {
            assertion =
              pkgs.myLib.countTrue [
                (endpointCfg.readiness-check.path != null)
                (endpointCfg.readiness-check.ExecStart != [])
                (endpointCfg.readyUnits != [])
              ]
              > 0;
            message = "myOpt.sleep-on-idle.${name}.endpoints.${endpointName} must configure at least one of readiness-check.path, readiness-check.ExecStart, or readyUnits.";
          })
          cfg.endpoints
      )
      instances);

    systemd.services = mkMerge (mapAttrsToList (
        name: cfg:
          mkMerge [
            (mkMerge (mapAttrsToList (endpointName: endpointCfg: let
                inherit (endpointCfg) proxy origin;
                readiness-check = endpointCfg.readiness-check;
                socketUnit = "${proxy.name}.socket";
                readiness-units =
                  endpointCfg.readyUnits
                  ++ (optional (has-readiness-check endpointCfg) "${readiness-check.name}.service");
                requires_and_after = [socketUnit cfg.freezeUnit] ++ readiness-units;
              in {
                ${proxy.name} = {
                  requires = requires_and_after;
                  after = requires_and_after;
                  serviceConfig.ExecStart = "${systemd-socket-proxyd} --exit-idle-time=${toString cfg.exit-idle-time} ${origin.ip-socket}";
                };
              })
              cfg.endpoints))
            (mkMerge (mapAttrsToList (
                endpointName: endpointCfg: let
                  readiness-check = endpointCfg.readiness-check;
                in
                  optionalAttrs (has-readiness-check endpointCfg) {
                    ${readiness-check.name} = {
                      serviceConfig = {
                        Type = "oneshot";
                        TimeoutStartSec = cfg.TimeoutStartSec;
                        ExecStart = readiness-check-command endpointCfg ++ readiness-check.ExecStart;
                      };
                    };
                  }
              )
              cfg.endpoints))
          ]
      )
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (name: cfg: (mkMerge (mapAttrsToList (_: endpointCfg: {
        ${endpointCfg.netns-id} = {
          set-network-namespace = {
            systemd-services =
              [endpointCfg.proxy.name]
              ++ (optional (has-readiness-check endpointCfg) endpointCfg.readiness-check.name);
            systemd-sockets = [endpointCfg.proxy.name];
          };
        };
      }) (filterAttrs (_: endpointCfg: endpointCfg.netns-id != null) cfg.endpoints))))
      instances);
  };
}
