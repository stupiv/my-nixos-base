{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  matrixInstance = cfg:
    config.myOpt.message-to-matrix.${cfg.message-to-matrix-id} or null;
in {
  options.myOpt.pancake-to-frappe-crm-v16 = mkOption {
    description = "Pancake.vn to Frappe CRM v16 synchronization instances with Squid-restricted egress and Matrix error notifications.";
    example = literalExpression ''
      {
        crm = {
          enable = true;
          frappe-url = "https://crm.example.com";
          external-id-field = "custom_pancake_customer_id";
          repair-interval = "*:0/5";
          webhook-allowed-ips = [ "203.171.22.6" ];
          message-to-matrix-id = "pancake-alerts";
          squid = {
            http-port = 3130;
            proxy-port = 3131;
          };
          modules.proxy-compose = {hostname = "pancake-sync.example.com";};
          sops.credentials = {
            pancake-page-id = {
              key = "pancake-page-id";
              sopsFile = ./secrets/pancake-page-id.sops;
            };
            pancake-page-access-token = {
              key = "pancake-page-access-token";
              sopsFile = ./secrets/pancake-page-access-token.sops;
            };
            frappe-api-key = {
              key = "frappe-api-key";
              sopsFile = ./secrets/frappe-api-key.sops;
            };
            frappe-api-secret = {
              key = "frappe-api-secret";
              sopsFile = ./secrets/frappe-api-secret.sops;
            };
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
          description = "Enable this one-way Pancake to Frappe CRM synchronization instance.";
          example = true;
        };
        pancake-url = mkOption {
          type = types.singleLineStr;
          default = "https://pages.fm/api/public_api/v2";
          readOnly = true;
          description = "Fixed HTTPS URL for the Pancake public API v2.";
        };
        frappe-url = mkOption {
          type = types.singleLineStr;
          description = "HTTPS URL on port 443 with a DNS hostname for the Frappe CRM v16 site.";
          example = "https://crm.example.com";
        };
        doctype = mkOption {
          type = types.singleLineStr;
          default = "CRM Lead";
          readOnly = true;
          description = "Frappe CRM lead DocType.";
        };
        external-id-field = mkOption {
          type = types.singleLineStr;
          description = "Unique field on the Frappe doctype containing the Pancake customer ID.";
          example = "custom_pancake_customer_id";
        };
        repair-interval = mkOption {
          type = types.singleLineStr;
          description = "systemd calendar expression for the incremental repair run.";
          example = "*:0/5";
        };
        webhook-allowed-ips = mkOption {
          type = types.listOf types.singleLineStr;
          default = [];
          readOnly = true;
          description = "Pancake source IPs or CIDRs accepted by the Caddy webhook route; define this allowlist exactly once in the host configuration.";
          example = ["203.171.22.6"];
        };
        message-to-matrix-id = mkOption {
          type = types.singleLineStr;
          description = "Enabled myOpt.message-to-matrix instance used for webhook and repair failure alerts.";
          example = "pancake-alerts";
        };
        squid = {
          http-port = mkOption {
            type = types.port;
            description = "Unique host-side TCP port used by this instance's Squid HTTP listener.";
            example = 3130;
          };
          proxy-port = mkOption {
            type = types.port;
            description = "Loopback TCP port used inside this instance's network namespace to reach Squid.";
            example = 3131;
          };
        };
        modules.proxy-compose = mkOption {
          type = types.anything;
          description = "Proxy-compose host configuration; Caddy is required and Cloudflared is disabled for this route.";
          example = {hostname = "pancake-sync.example.com";};
        };
        sops.credentials = {
          pancake-page-id = {
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier for the Pancake page ID.";
              example = "pancake-page-id";
            };
            sopsFile = mkOption {
              type = types.path;
              description = "SOPS-encrypted plain-text file containing the Pancake page ID.";
              example = literalExpression "./secrets/pancake-page-id.sops";
            };
          };
          pancake-page-access-token = {
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier for the Pancake page access token.";
              example = "pancake-page-access-token";
            };
            sopsFile = mkOption {
              type = types.path;
              description = "SOPS-encrypted plain-text file containing the Pancake page access token.";
              example = literalExpression "./secrets/pancake-page-access-token.sops";
            };
          };
          frappe-api-key = {
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier for the Frappe API key.";
              example = "frappe-api-key";
            };
            sopsFile = mkOption {
              type = types.path;
              description = "SOPS-encrypted plain-text file containing the Frappe API key.";
              example = literalExpression "./secrets/frappe-api-key.sops";
            };
          };
          frappe-api-secret = {
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier for the Frappe API secret.";
              example = "frappe-api-secret";
            };
            sopsFile = mkOption {
              type = types.path;
              description = "SOPS-encrypted plain-text file containing the Frappe API secret.";
              example = literalExpression "./secrets/frappe-api-secret.sops";
            };
          };
        };
        systemd-credential-names = {
          pancake-page-id = mkOption {
            type = types.singleLineStr;
            default = "pancake-page-id";
            description = "systemd credential name for the Pancake page ID.";
            example = "pancake-page-id";
          };
          pancake-page-access-token = mkOption {
            type = types.singleLineStr;
            default = "pancake-page-access-token";
            description = "systemd credential name for the Pancake page access token.";
            example = "pancake-page-access-token";
          };
          frappe-api-key = mkOption {
            type = types.singleLineStr;
            default = "frappe-api-key";
            description = "systemd credential name for the Frappe API key.";
            example = "frappe-api-key";
          };
          frappe-api-secret = mkOption {
            type = types.singleLineStr;
            default = "frappe-api-secret";
            description = "systemd credential name for the Frappe API secret.";
            example = "frappe-api-secret";
          };
          matrix-totp-secret = mkOption {
            type = types.singleLineStr;
            default = "matrix-totp-secret";
            description = "systemd credential name for the Message-to-Matrix TOTP secret.";
            example = "matrix-totp-secret";
          };
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          default = "pancake-to-frappe-crm-v16-${name}";
          description = "Generated systemd service prefix for this instance.";
          example = "pancake-to-frappe-crm-v16-crm";
        };
        serviceUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.serviceName}.service";
          readOnly = true;
          description = "Generated systemd service unit for this instance.";
          example = "pancake-to-frappe-crm-v16-crm.service";
        };
        repairServiceName = mkOption {
          type = types.singleLineStr;
          default = "${cfg.serviceName}-repair";
        };
        repairServiceUnit = mkOption {
          type = types.singleLineStr;
          default = "${cfg.repairServiceName}.service";
          readOnly = true;
        };
        readyServiceName = mkOption {
          type = types.singleLineStr;
          default = "${cfg.serviceName}-ready";
          description = "Systemd readiness service name for this instance.";
          example = "pancake-to-frappe-crm-v16-crm-ready";
        };
        netns-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Network namespace instance used by the service and its Squid proxy.";
          example = "pancake-crm";
        };
        squid-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Squid instance used for this service's outbound HTTPS.";
          example = "pancake-crm";
        };
        sleep-on-idle-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Sleep-on-idle instance used to expose the webhook socket.";
          example = "pancake-crm";
        };
        proxy-compose-id = mkOption {
          type = types.singleLineStr;
          default = name;
          description = "Proxy-compose instance that publishes this webhook.";
          example = "pancake-crm";
        };
        stateDir = mkOption {
          type = types.strMatching "^/var/lib/.+[^/]$";
          description = "Generated persistent directory for the synchronization cursor and state.";
          example = "/var/lib/pancake-to-frappe-crm-v16/crm";
        };
        socketPath = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          default = "/run/pancake-to-frappe-crm-v16/${name}/webhook.sock";
          description = "Generated Unix socket path for the webhook server.";
          example = "/run/pancake-to-frappe-crm-v16-crm/webhook.sock";
        };
        userName = mkOption {
          type = types.singleLineStr;
          default = "p2fd-${name}";
          description = "Generated transient systemd user shared by the webhook and repair units.";
          example = "p2fd-crm";
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    sops.secrets = mkMerge (
      mapAttrsToList (_: cfg:
        listToAttrs (map (credential: nameValuePair credential.key {
          inherit (credential) sopsFile;
          format = "binary";
          restartUnits = [cfg.serviceUnit cfg.repairServiceUnit];
        }) (attrValues cfg.sops.credentials))
      )
      instances
      ++ mapAttrsToList (_: cfg: let
        matrix = matrixInstance cfg;
      in
        if matrix == null || !matrix.enable
        then {}
        else {
          ${matrix.sops.totp-secret-key}.restartUnits = [cfg.serviceUnit cfg.repairServiceUnit];
        })
      instances
    );

    systemd.sockets = mkMerge (mapAttrsToList (name: cfg: let
      endpoint = config.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id}.endpoints.default;
      matrix = matrixInstance cfg;
      matrixEndpoint =
        if matrix == null || !matrix.enable
        then null
        else config.myOpt.sleep-on-idle.${matrix.sleep-on-idle-id}.endpoints.default;
    in
      {
        ${endpoint.proxy.name}.socketConfig = {
          SocketMode = "0660";
          SocketUser = "root";
          SocketGroup = "caddy";
        };
      }
      // optionalAttrs (matrixEndpoint != null) {
        ${matrixEndpoint.proxy.name}.socketConfig = {
          SocketMode = "0666";
          SocketUser = "root";
        };
      })
    instances);

    myOpt.proxy-compose = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.proxy-compose-id} = mkMerge [
          cfg.modules.proxy-compose
          {
            enable = true;
            sleep-on-idle-id = cfg.sleep-on-idle-id;
            modules = {
              cloudflared = mkForce {};
              caddy = {
                add-handle-reverse-proxy = false;
                request_body.max_size = "1MiB";
                mk-extraConfig = caddyCfg: ''
                  route {
                    @blocked not remote_ip ${concatStringsSep " " cfg.webhook-allowed-ips}
                    respond @blocked 403
                    reverse_proxy ${caddyCfg.caddy-origin-socket} {
                      header_up X-Forwarded-For {http.request.remote.host}
                    }
                  }
                '';
              };
              sleep-on-idle = {
                health-check.path = "/healthz/readiness";
                endpoints.default.origin.ip-socket = cfg.socketPath;
                set-cgroup-parent.systemd-services = [cfg.serviceName];
                set-cgroup-parent.oci-containers = [];
                set-cgroup-parent.nixos-containers = [];
              };
            };
          }
        ];
      })
      instances);
  };
}
