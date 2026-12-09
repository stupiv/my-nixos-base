{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib; let
  outerCfg = config;
  enabled = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.message-to-matrix;
  defaultPackage = pkgs.callPackage ./package.nix {
    fenix = inputs.fenix.packages.${pkgs.system};
  };
in {
  options.myOpt.message-to-matrix = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        room-id = mkOption {
          type = types.singleLineStr;
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          default = "message-to-matrix-${name}";
          readOnly = true;
        };
        socket-path = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          default = "/run/${cfg.serviceName}/message-to-matrix.sock";
        };
        package = mkOption {
          type = types.package;
          default = defaultPackage;
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
        };
        sops = {
          sopsFile = mkOption {
            type = types.path;
          };
          username-key = mkOption {
            type = types.singleLineStr;
            default = "${name}-message-to-matrix-username";
          };
          password-key = mkOption {
            type = types.singleLineStr;
            default = "${name}-message-to-matrix-password";
          };
          homeserver-key = mkOption {
            type = types.singleLineStr;
            default = "${name}-message-to-matrix-homeserver";
          };
          totp-secret-key = mkOption {
            type = types.singleLineStr;
            default = "${name}-message-to-matrix-totp-secret";
          };
        };
      };
    }));
  };

  config = mkIf (enabled != {}) {
    sops.secrets = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sops.username-key} = {inherit (cfg.sops) sopsFile;};
        ${cfg.sops.password-key} = {inherit (cfg.sops) sopsFile;};
        ${cfg.sops.homeserver-key} = {inherit (cfg.sops) sopsFile;};
        ${cfg.sops.totp-secret-key} = {inherit (cfg.sops) sopsFile;};
      })
      enabled);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.serviceName} = {
          wantedBy = ["multi-user.target"];
          serviceConfig = {
            ExecStart = concatStringsSep " " [
              "${cfg.package}/bin/message-to-matrix"
              "--socket ${cfg.socket-path}"
              "--room-id ${escapeShellArg cfg.room-id}"
              "--curl ${getExe pkgs.curl}"
            ];
            RuntimeDirectory = cfg.serviceName;
            RuntimeDirectoryMode = "0750";
            DynamicUser = true;
            Restart = "on-failure";
            LoadCredential = [
              "matrix-username:${outerCfg.sops.secrets.${cfg.sops.username-key}.path}"
              "matrix-password:${outerCfg.sops.secrets.${cfg.sops.password-key}.path}"
              "matrix-homeserver:${outerCfg.sops.secrets.${cfg.sops.homeserver-key}.path}"
              "totp-secret:${outerCfg.sops.secrets.${cfg.sops.totp-secret-key}.path}"
            ];
            NoNewPrivileges = true;
            PrivateTmp = true;
            PrivateDevices = true;
            PrivateIPC = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            ProtectKernelTunables = true;
            ProtectProc = "invisible";
            ProcSubset = "pid";
            DevicePolicy = "closed";
            CapabilityBoundingSet = "";
            AmbientCapabilities = "";
            KeyringMode = "private";
            LimitCORE = 0;
            LockPersonality = true;
            MemoryDenyWriteExecute = true;
            RemoveIPC = true;
            RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = ["@system-service" "~@privileged" "~@resources"];
            UMask = "0077";
          };
        };

        "${cfg.serviceName}-ready" = {
          wantedBy = ["multi-user.target"];
          after = ["${cfg.serviceName}.service"];
          wants = ["${cfg.serviceName}.service"];
          path = [pkgs.curl pkgs.coreutils];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            ready=0
            for ((i = 0; i < 30; i++)); do
              if curl -sf --unix-socket ${cfg.socket-path} http://localhost/healthz >/dev/null 2>&1; then
                ready=1
                break
              fi
              sleep 1
            done
            if [ "$ready" -ne 1 ]; then
              echo "message-to-matrix did not become ready on ${cfg.socket-path}" >&2
              exit 1
            fi
          '';
        };
      })
      enabled);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          endpoints.default.origin.ip-socket = cfg.socket-path;
          health-check.path = "/healthz";
          set-cgroup-parent.systemd-services = [cfg.serviceName];
        };
      })
      enabled);
  };
}
