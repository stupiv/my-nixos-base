{
  config,
  lib,
  pkgs,
  inputs,
  utils,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.message-to-matrix or {});
  defaultPackage = pkgs.callPackage ./package.nix {
    fenix = inputs.fenix.packages.${pkgs.system};
  };
  hostFromUrl = url: let
    match = builtins.match "^https://([A-Za-z0-9.-]+)(/.*)?$" url;
  in
    if match == null
    then null
    else builtins.elemAt match 0;
  validEgressUrl = url: let
    host = hostFromUrl url;
    normalizedHost =
      if host == null
      then null
      else removeSuffix "." (toLower host);
  in
    normalizedHost != null && normalizedHost != "localhost" && builtins.match ".*[A-Za-z].*" host != null;
in {
  options.myOpt.message-to-matrix = mkOption {
    description = "TOTP-authenticated Matrix message services with Squid-restricted HTTPS egress.";
    example = literalExpression ''
      {
        alerts = {
          enable = true;
          homeserver-url = "https://matrix.example.org";
          room-id = "!room:example.org";
          socket-path = "/run/message-to-matrix-alerts/message-to-matrix.sock";
          netns-id = "alerts";
          squid-id = "alerts";
          sleep-on-idle-id = "alerts";
          squid = {
            http-port = 3128;
            proxy-port = 3129;
          };
          sops = {
            sopsFile = ./secrets/message-to-matrix.json;
            username-key = "matrix-username";
            password-key = "matrix-password";
            totp-secret-key = "matrix-totp-secret";
          };
        };
      }
    '';
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          description = "Enable this Matrix message service.";
          example = true;
        };
        homeserver-url = mkOption {
          type = types.singleLineStr;
          description = "HTTPS URL on port 443 with a DNS hostname; Squid restricts egress to this homeserver.";
          example = "https://matrix.example.org";
        };
        room-id = mkOption {
          type = types.singleLineStr;
          description = "Matrix room ID that receives messages from this service.";
          example = "!room:example.org";
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          default = "message-to-matrix-${name}";
          description = "Generated systemd service name for this message-to-matrix instance.";
          example = "message-to-matrix-alerts";
        };
        serviceUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.serviceName}.service";
          readOnly = true;
          description = "Generated systemd service unit for this instance.";
          example = "message-to-matrix-alerts.service";
        };
        readyServiceName = mkOption {
          type = types.singleLineStr;
          default = "${cfg.serviceName}-ready";
          description = "Systemd readiness service name for this instance.";
          example = "message-to-matrix-alerts-ready";
        };
        netns-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Network namespace instance used by the service and its Squid proxy.";
          example = "matrix-alerts";
        };
        squid-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Squid instance used for this service's outbound HTTPS.";
          example = "matrix-alerts";
        };
        socket-path = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          default = "/run/message-to-matrix/${name}/message-to-matrix.sock";
          description = "Unix socket used by clients to submit authenticated Matrix messages.";
          example = "/run/message-to-matrix-alerts/message-to-matrix.sock";
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Name of the sleep-on-idle instance that exposes the service socket and thaws the service on demand.";
          example = "matrix-alerts";
        };
        squid = {
          http-port = mkOption {
            type = types.port;
            description = "Unique host-side TCP port used by the Squid HTTP listener for this instance.";
            example = 3128;
          };
          proxy-port = mkOption {
            type = types.port;
            description = "Loopback TCP port used inside this instance's network namespace to reach Squid.";
            example = 3129;
          };
        };
        sops = {
          sopsFile = mkOption {
            type = types.path;
            description = "SOPS-encrypted JSON file containing the Matrix username, password, and TOTP secret.";
            example = literalExpression "./secrets/message-to-matrix.json";
          };
          username-key = mkOption {
            type = types.singleLineStr;
            description = "SOPS key containing the Matrix username.";
            example = "matrix-username";
          };
          password-key = mkOption {
            type = types.singleLineStr;
            description = "SOPS key containing the Matrix password.";
            example = "matrix-password";
          };
          totp-secret-key = mkOption {
            type = types.singleLineStr;
            description = "SOPS key containing the base32 TOTP secret used to authenticate local clients.";
            example = "matrix-totp-secret";
          };
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    assertions = flatten (mapAttrsToList (name: cfg: [
        {
          assertion = builtins.match "^[a-z0-9_-]{1,32}$" name != null;
          message = "myOpt.message-to-matrix instance names must be 1 to 32 lowercase alphanumeric, underscore, or hyphen characters.";
        }
        {
          assertion = validEgressUrl cfg.homeserver-url;
          message = "myOpt.message-to-matrix.${name}.homeserver-url must be HTTPS on port 443 with a DNS hostname outside localhost.";
        }
        {
          assertion = builtins.dirOf cfg.socket-path == "/run/${cfg.serviceName}";
          message = "myOpt.message-to-matrix.${name}.socket-path must be below /run/${cfg.serviceName}.";
        }
        {
          assertion =
            !(config.myOpt.netns.${cfg.netns-id}.public-egress.ipv4.enable or false)
            && !(config.myOpt.netns.${cfg.netns-id}.public-egress.ipv6.enable or false);
          message = "myOpt.message-to-matrix.${name} must not enable direct public egress in its network namespace; outbound HTTPS must use Squid.";
        }
      ])
      instances);

    sops.secrets = mkMerge (mapAttrsToList (_: cfg: let
        restartUnits = [cfg.serviceUnit];
        secretConfig = {
          inherit (cfg.sops) sopsFile;
          inherit restartUnits;
        };
      in {
        ${cfg.sops.username-key} = secretConfig;
        ${cfg.sops.password-key} = secretConfig;
        ${cfg.sops.totp-secret-key} = secretConfig;
      })
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg: let
        squid = config.myOpt.squid.${cfg.squid-id};
        healthCheckUnit = "${squid.health-check.serviceName}.service";
      in {
        ${cfg.serviceName} = {
          wantedBy = ["multi-user.target"];
          after = [healthCheckUnit];
          requires = [healthCheckUnit];
          serviceConfig = {
            ExecStart = utils.escapeSystemdExecArgs [
              "${defaultPackage}/bin/message-to-matrix"
              "--socket"
              cfg.socket-path
              "--room-id"
              cfg.room-id
              "--homeserver-url"
              cfg.homeserver-url
            ];
            RuntimeDirectory = cfg.serviceName;
            RuntimeDirectoryMode = "0750";
            DynamicUser = true;
            Restart = "on-failure";
            LoadCredential = [
              "matrix-username:${config.sops.secrets.${cfg.sops.username-key}.path}"
              "matrix-password:${config.sops.secrets.${cfg.sops.password-key}.path}"
              "totp-secret:${config.sops.secrets.${cfg.sops.totp-secret-key}.path}"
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

        "${cfg.readyServiceName}" = {
          wantedBy = ["multi-user.target"];
          after = [cfg.serviceUnit];
          wants = [cfg.serviceUnit];
          path = [pkgs.curl];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = utils.escapeSystemdExecArgs [
              "${pkgs.curl}/bin/curl"
              "--fail"
              "--silent"
              "--show-error"
              "--unix-socket"
              cfg.socket-path
              "http://localhost/healthz"
            ];
          };
        };
      })
      instances);

    myOpt.squid = mkMerge (mapAttrsToList (name: cfg: let
        host = hostFromUrl cfg.homeserver-url;
      in {
        ${cfg.squid-id} = {
          enable = true;
          package = pkgs.squid;
          netns-id = cfg.netns-id;
          sleep-on-idle-id = cfg.sleep-on-idle-id;
          tcp-to-unix.origin.port = cfg.squid.http-port;
          unix-to-tcp.proxy.port = cfg.squid.proxy-port;
          egress-restriction.fqdns = optional (host != null) host;
        };
      })
      instances);

    myOpt.netns = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.netns-id} = {
          enable = true;
          ipv4.disable = false;
          set-network-namespace = {
            systemd-services = [cfg.serviceName];
            systemd-sockets = [];
            oci-containers = [];
            nixos-containers = [];
          };
        };
      })
      instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.sleep-on-idle-id} = {
          endpoints.default.origin.ip-socket = cfg.socket-path;
          health-check.path = "/healthz";
          set-cgroup-parent.systemd-services = [cfg.serviceName];
        };
      })
      instances);
  };
}
