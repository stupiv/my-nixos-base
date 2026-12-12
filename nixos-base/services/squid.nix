{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.squid;
  dnscrypt-cfg = outerCfg.myOpt.dnscrypt;
  configFiles = mapAttrs (name: cfg: let
    text = ''
      cache_log stdio:/var/log/squid-${name}/cache.log
      access_log stdio:/var/log/squid-${name}/access.log
      cache_store_log stdio:/var/log/squid-${name}/store.log
      cache_dir ufs /var/lib/${cfg.StateDirectory} 100 16 256
      pid_filename /run/${cfg.RuntimeDirectory}/squid.pid

      http_port ${pkgs.myLib.bracketIpv6 "${cfg.host}:${toString cfg.port}"}
      http_access deny manager
      ${optionalString cfg.egress-restriction.enable ''
        acl my_squid_connect method CONNECT
        acl my_squid_https_port port 443
        acl my_squid_allowed_fqdns dstdomain -n ${concatStringsSep " " cfg.egress-restriction.fqdns}
        http_access deny !my_squid_connect
        http_access deny my_squid_connect !my_squid_https_port
        http_access deny my_squid_connect my_squid_https_port !my_squid_allowed_fqdns
        http_access allow my_squid_connect my_squid_https_port my_squid_allowed_fqdns
      ''}
      ${optionalString (!cfg.egress-restriction.enable) ''
        http_access allow all
      ''}
      ${cfg.extraConfig}
    '';
  in
    if cfg.validateConfig
    then
      pkgs.runCommand "squid-${name}.conf" {
        inherit text;
        passAsFile = ["text"];
        preferLocalBuild = true;
        allowSubstitutes = false;
      } ''
        cp "$textPath" "$out"
        ${cfg.package}/bin/squid -k parse -f "$out"
      ''
    else pkgs.writeText "squid-${name}.conf" text)
  instances;
in {
  imports = [
    ./systemd-socket-proxyd.nix
    ./sleep-on-idle
  ];

  options.myOpt.squid = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
      squidName = innerArgs.name;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        sleep-on-idle-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id};
          readOnly = true;
        };
        host = mkOption {
          type = types.singleLineStr;
          default = "::1";
          description = "Host-side address on which Squid listens.";
        };
        port = mkOption {
          type = types.port;
          description = "Host-side TCP port on which Squid listens.";
        };
        StateDirectory = mkOption {
          type = types.addCheck (types.strMatching "^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$") (s: s != "private" && !(hasPrefix "private/" s));
          default = "squid-${name}";
        };
        RuntimeDirectory = mkOption {
          type = types.strMatching "^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$";
          default = "squid-${name}";
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          default = "squid-${name}";
        };
        package = mkOption {
          type = types.package;
        };
        extraConfig = mkOption {
          type = types.lines;
          default = '''';
        };
        validateConfig = mkOption {
          type = types.bool;
          default = true;
        };
        readyServiceName = mkOption {
          type = types.singleLineStr;
          default = "squid-readiness-check-${name}";
        };
        readyUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.readyServiceName}.service";
          readOnly = true;
        };
        readiness-check = {
          timeout = mkOption {
            type = types.ints.positive;
            default = 10 * 60;
            description = "Maximum time in seconds to wait for all configured egress FQDNs to become reachable.";
          };
          command = mkOption {
            type = types.singleLineStr;
            default = getExe (pkgs.writeShellApplication {
              name = "squid-readiness-check-${name}";
              runtimeInputs = [pkgs.coreutils pkgs.curl];
              text = ''
                ${optionalString (cfg.egress-restriction.fqdns == []) ''
                  echo "No FQDNs are configured for the Squid health check." >&2
                  exit 1
                ''}
                proxy_args=(--proxy ${escapeShellArg "http://${pkgs.myLib.bracketIpv6 "${cfg.host}:${toString cfg.port}"}"})
                if [[ "''${1:-}" == "--via-socket" ]]; then
                  proxy_args=(--proxy http://localhost --unix-socket ${escapeShellArg cfg.unix-socket})
                fi
                start=$SECONDS
                while true; do
                  pids=()
                  ${concatMapStringsSep "\n" (fqdn: ''
                    curl \
                      --silent \
                      --show-error \
                      --noproxy "" \
                      "''${proxy_args[@]}" \
                      --connect-timeout 3 \
                      --max-time 10 \
                      --output /dev/null \
                      ${escapeShellArg "https://${removePrefix "." fqdn}/"} &
                    pids+=("$!")
                  '')
                  cfg.egress-restriction.fqdns}
                  status=0
                  for pid in "''${pids[@]}"; do
                    wait "$pid" || status=1
                  done
                  if (( status == 0 )); then
                    echo "Squid egress is healthy."
                    exit 0
                  fi
                  elapsed=$((SECONDS - start))
                  if (( elapsed >= ${toString cfg.readiness-check.timeout} )); then
                    echo "Squid egress did not become healthy within ${toString cfg.readiness-check.timeout} seconds." >&2
                    exit 1
                  fi
                  echo "Squid egress is not ready; retrying in 5 seconds..." >&2
                  sleep 5
                done
              '';
            });
            readOnly = true;
            description = "Check HTTPS connectivity to every configured egress FQDN through this Squid instance.";
          };
        };
        egress-restriction = {
          enable = mkOption {
            type = types.bool;
            default = true;
          };
          fqdns = mkOption {
            type = types.listOf (types.singleLineStr);
            default = [];
          };
        };
        unix-socket = mkOption {
          type = types.strMatching "^/run/[^/]+/.*[^/]$";
          default = "/run/squid/${name}/${name}.sock";
        };
        clients = mkOption {
          default = {};
          type = types.attrsOf (types.submodule ({
              name,
              config,
              ...
            } @ clientArgs: let
              clientName = clientArgs.name;
              clientCfg = clientArgs.config;
            in {
              options = {
                enable = mkOption {
                  type = types.bool;
                  default = true;
                };
                modules.systemd-socket-proxyd = mkOption {
                  type = types.attrs;
                  default = {};
                  description = "Additional options merged into this client's socket-proxyd instance.";
                };
                systemd-socket-proxyd-id = mkOption {
                  type = types.singleLineStr;
                  default = "${squidName}-${clientName}";
                };
                systemd-socket-proxyd-cfg = mkOption {
                  type = types.anything;
                  default = outerCfg.myOpt.systemd-socket-proxyd.${clientCfg.systemd-socket-proxyd-id};
                  readOnly = true;
                };
                netns-cfg = mkOption {
                  type = types.anything;
                  default = outerCfg.myOpt.netns.${clientCfg.systemd-socket-proxyd-cfg.netns-id};
                  readOnly = true;
                };
                set-env-vars = mkOption {
                  type = types.anything;
                  default = netns-cfg.set-network-namespace;
                  readOnly = true;
                };
                environment = {
                  HTTP_PROXY = mkOption {
                    type = types.strMatching "^http.+[^/]$";
                    default = "http://${clientCfg.systemd-socket-proxyd-cfg.proxy.ip-socket}";
                    readOnly = true;
                  };
                  HTTPS_PROXY = mkOption {
                    type = types.strMatching "^http.+[^/]$";
                    default = clientCfg.environment.HTTP_PROXY;
                    readOnly = true;
                  };
                  NO_PROXY = mkOption {
                    type = types.singleLineStr;
                    default = "localhost,127.0.0.1,::1";
                  };
                };
              };
            }));
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    assertions = concatLists (
      mapAttrsToList (name: cfg: ([
          {
            assertion = dnscrypt-cfg.enable;
            message = "Sorry, we haven't implemented the logic without dnscrypt-proxy yet.";
          }
          {
            assertion = !cfg.egress-restriction.enable || cfg.egress-restriction.fqdns != [];
            message = "myOpt.squid.${name}.egress-restriction.fqdns must be non-empty when myOpt.squid.${name}.egress-restriction.enable is true";
          }
        ]
        ++ (mapAttrsToList (clientName: client: {
            assertion =
              !(config.myOpt.netns.${client.netns-id}.public-egress.ipv4.enable or false)
              && !(config.myOpt.netns.${client.netns-id}.public-egress.ipv6.enable or false);
            message = "myOpt.netns.${client.netns-id} for myOpt.squid.${name}.clients.${clientName} must not enable direct public egress; outbound HTTPS must use Squid.";
          })
          cfg.clients)
        ++ (mapAttrsToList (clientName: client: {
            assertion =
              client.systemd-socket-proxyd-cfg.enable
              && client.sleep-on-idle-id != ""
              && client.systemd-socket-proxyd-cfg.proxy.ip-socket == pkgs.myLib.bracketIpv6 "${client.systemd-socket-proxyd-cfg.proxy.host}:${toString client.proxy-port}"
              && client.systemd-socket-proxyd-cfg.origin.port == null
              && client.systemd-socket-proxyd-cfg.origin.ip-socket == cfg.unix-socket;
            message = "myOpt.squid.${name}.clients.${clientName} must expose exactly its TCP proxy port and connect to the Squid Unix socket.";
          })
          cfg.clients)))
      instances
    );

    systemd.services = mkMerge (
      (mapAttrsToList (name: cfg: {
          ${cfg.readyServiceName}.serviceConfig = {
            requires = [dnscrypt-cfg.readyUnit];
            after = [dnscrypt-cfg.readyUnit];
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "${toString (cfg.readiness-check.timeout + 15)}s";
            ExecStart = "${cfg.readiness-check.command} --via-socket";
          };
          ${cfg.sleep-on-idle-cfg.endpoints.default.proxy.name}.serviceConfig = {
            ExecStartPre = mkForce cfg.readiness-check.command; # This is a workaround.
            TimeoutStartSec = mkForce (cfg.readiness-check.timeout + 15); # This is a workaround.
          };
          ${cfg.serviceName} = {
            requires = [dnscrypt-cfg.readyUnit];
            after = [dnscrypt-cfg.readyUnit];
            restartTriggers = [configFiles.${name} cfg.package];
            environment.TMPDIR = "%t/${cfg.RuntimeDirectory}";
            serviceConfig = {
              Type = "notify";
              NotifyAccess = "all";
              DynamicUser = true;
              User = "squid-${name}";
              Group = "squid-${name}";
              StateDirectory = cfg.StateDirectory;
              StateDirectoryMode = "0700";
              RuntimeDirectory = cfg.RuntimeDirectory;
              RuntimeDirectoryMode = "0700";
              LogsDirectory = "squid-${name}";
              LogsDirectoryMode = "0700";
              WorkingDirectory = "%S/${cfg.StateDirectory}";
              ExecStartPre = "${cfg.package}/bin/squid --foreground -z -f ${configFiles.${name}}";
              ExecStart = "${cfg.package}/bin/squid --foreground -YCs -f ${configFiles.${name}}";
              KillMode = "mixed";
              Restart = "on-failure";
              NoNewPrivileges = true;
              PrivateTmp = true;
              PrivateDevices = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              ProtectControlGroups = true;
              ProtectKernelModules = true;
              ProtectKernelTunables = true;
              CapabilityBoundingSet = "";
              LimitCORE = 0;
              UMask = "0077";
            };
          };
        })
        instances)
      ++ (concatLists (
        mapAttrsToList (_: cfg: (
          mapAttrsToList (_: client:
            genAttrs client.set-env-vars.systemd-services (_: {
              inherit (client) environment;
            }))
          cfg.clients
        ))
        instances
      ))
    );
    virtualisation.oci-containers.containers = mkMerge (concatLists (
      mapAttrsToList (_: cfg: (
        mapAttrsToList (_: client:
          genAttrs client.set-env-vars.oci-containers (_: {
            inherit (client) environment;
          }))
        cfg.clients
      ))
      instances
    ));
    containers = mkMerge (concatLists (
      mapAttrsToList (_: cfg: (
        mapAttrsToList (_: client: (
          genAttrs client.set-env-vars.nixos-containers (_: {
            config.environment.variables = client.environment;
          })
        ))
        cfg.clients
      ))
      instances
    ));

    myOpt.systemd-socket-proxyd = mkMerge (concatLists (
      mapAttrsToList (_: cfg: (
        mapAttrsToList (_: client: {
          ${client.systemd-socket-proxyd-id} = mkMerge [
            client.modules.systemd-socket-proxyd
            {
              origin = {
                serviceName = cfg.sleep-on-idle-cfg.endpoints.default.proxy.name;
                ip-socket = cfg.unix-socket;
              };
            }
          ];
        })
        cfg.clients
      ))
      instances
    ));

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (_: cfg: {
        ${cfg.sleep-on-idle-id} = {
          endpoints.default = {
            origin = {inherit (cfg) host port;};
            proxy.ip-socket = cfg.unix-socket;
          };
          health-check.path = "/"; # This is a workaround.
          set-cgroup-parent.systemd-services = [cfg.serviceName];
        };
      })
      instances);
  };
}
