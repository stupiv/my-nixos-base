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
          message-to-matrix-id = "pancake-alerts";
          squid = {
            http-port = 3130;
            proxy-port = 3131;
          };
          modules.proxy-compose = {hostname = "pancake-sync.example.com";};
          sops.credentials = {
          sopsFile = mkOption {
            type = types.path;
            description = "Shared SOPS-encrypted YAML file containing the four credentials as plain-text scalar values.";
            example = literalExpression "./secrets/pancake-to-frappe-crm-v16.yaml";
          };
          pancake-page-id.key = mkOption {
            type = types.singleLineStr;
            description = "Required sops-nix secret identifier and YAML key path for the Pancake page ID.";
            example = "pancake-page-id";
          };
          pancake-page-access-token.key = mkOption {
            type = types.singleLineStr;
            description = "Required sops-nix secret identifier and YAML key path for the Pancake page access token.";
            example = "pancake-page-access-token";
          };
          frappe-api-key.key = mkOption {
            type = types.singleLineStr;
            description = "Required sops-nix secret identifier and YAML key path for the Frappe API key.";
            example = "frappe-api-key";
          };
          frappe-api-secret.key = mkOption {
            type = types.singleLineStr;
            description = "Required sops-nix secret identifier and YAML key path for the Frappe API secret.";
            example = "frappe-api-secret";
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
          sopsFile = cfg.sops.credentials.sopsFile;
          key = credential.key;
          restartUnits = [cfg.serviceUnit cfg.repairServiceUnit];
        }) (attrValues (removeAttrs cfg.sops.credentials ["sopsFile"])))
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
