{
  config,
  lib,
  ...
}:
with lib; let
  outerCfg = config;
  stateDirectoryType = types.addCheck (types.strMatching "^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$") (s: s != "private" && !(hasPrefix "private/" s));
  instances = filterAttrs (_: cfg: cfg.enable) (outerCfg.myOpt.pancake-to-frappe-crm-v16 or {});
  matrixInstance = cfg:
    outerCfg.myOpt.message-to-matrix.${cfg.message-to-matrix-id} or null;
in {
  options.myOpt.pancake-to-frappe-crm-v16 = mkOption {
    description = "Pancake.vn to Frappe CRM v16 synchronization instances with Squid-restricted egress and Matrix error notifications.";
    example = literalExpression ''
      {
        crm = {
          enable = true;
          frappe-url = "https://crm.example.com";
          external-id-field = "custom_pancake_customer_id";
          date-received-field = "custom_pancake_date_received";
          lead-source = "Pancake";
          duplicate-older-than = null;
          repair = {
            OnBootSec = "60min";
            OnUnitActiveSec = "60min";
            RandomizedDelaySec = "59sec";
          };
          message-to-matrix-id = "pancake-alerts";
          squid-id = "squid-crm";
          squid.proxy-port = 3131;
          modules.squid.port = 3130;
          modules.proxy-compose = {
            hostname = "pancake-sync.example.com";
            modules.cloudflared = {
              tunnel-id = "<tunnel-id>";
              sops.credential.sopsFile = ./secrets/cloudflared.yaml;
            };
          };
          sops = let
            sopsFile = ./secrets/pancake-to-frappe-crm-v16.yaml;
          in {
            pancake-page-id = {
              inherit sopsFile;
              key = "pancake-page-id";
            };
            pancake-page-access-token = {
              inherit sopsFile;
              key = "pancake-page-access-token";
            };
            frappe-api-key = {
              inherit sopsFile;
              key = "frappe-api-key";
            };
            frappe-api-secret = {
              inherit sopsFile;
              key = "frappe-api-secret";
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
        modules = {
          proxy-compose = mkOption {
            default = {};
            type = types.anything;
            description = "Proxy-compose host configuration with a Cloudflare Tunnel publishing the webhook directly.";
            example = literalExpression ''
              {
                hostname = "pancake-sync.example.com";
                modules.cloudflared = {
                  tunnel-id = "<tunnel-id>";
                  sops.credential.sopsFile = ./secrets/cloudflared.yaml;
                };
              }
            '';
          };
          squid = mkOption {
            default = {};
            type = types.anything;
            description = "Option set merged into the Squid instance that provides egress for this service.";
          };
        };
        webhook.StateDirectory = mkOption {
          type = stateDirectoryType;
          description = "The webhook stores queued events in this directory relative to /var/lib.";
          example = "pancake-to-frappe-crm-v16/crm/webhook";
        };
        repair.StateDirectory = mkOption {
          type = stateDirectoryType;
          description = "The repair service stores its synchronization cursor in this directory relative to /var/lib.";
          example = "pancake-to-frappe-crm-v16/crm/repair";
        };
        frappe-url = mkOption {
          type = types.singleLineStr;
          description = "HTTPS URL on port 443 with a DNS hostname for the Frappe CRM v16 site.";
          example = "https://crm.example.com";
        };
        external-id-field = mkOption {
          type = types.singleLineStr;
          description = "Unique field on the Frappe doctype containing the Pancake customer ID. Field name of the CRM Lead DocType, not the field label.";
          example = "custom_pancake_customer_id";
        };
        date-received-field = mkOption {
          type = types.singleLineStr;
          description = "Field on the Frappe doctype storing when the Pancake lead was received. Field name of the CRM Lead DocType, not the field label. Must be a Date field; the service writes the UTC+0 date as YYYY-MM-DD. Configure it explicitly; it has no default.";
          example = "custom_pancake_date_received";
        };
        lead-source = mkOption {
          type = types.singleLineStr;
          description = "Exact CRM Lead Source record name written to the CRM Lead source Link field. A Frappe administrator must create this record; the integration account does not need permission to manage CRM Lead Source records. Configure it explicitly; it has no default.";
          example = "Pancake";
        };
        duplicate-older-than = mkOption {
          type = types.nullOr (types.strMatching "[0-9]+(s|min|h|d|w)");
          default = null;
          description = "Duration before the current time for lead duplication, or null to disable age filtering and update existing leads regardless of their date received. When configured, the cutoff date is today in UTC+0 minus this duration, so it moves with every synchronization. An existing lead whose date received is older than the cutoff is left unchanged and synchronization creates a duplicate lead instead.";
          example = "30d";
        };
        repair.enable = mkOption {
          type = types.bool;
          description = "Enable scheduled cursor repair for this instance.";
        };
        webhook.enable = mkOption {
          type = types.bool;
          description = "Enable the webhook server and public endpoint for this instance.";
        };
        repair.OnBootSec = mkOption {
          type = types.singleLineStr;
          description = "systemd timer delay after boot before the first repair run.";
          example = "60min";
        };
        repair.OnUnitActiveSec = mkOption {
          type = types.singleLineStr;
          description = "systemd timer delay after the previous repair run.";
          example = "60min";
        };
        repair.RandomizedDelaySec = mkOption {
          type = types.singleLineStr;
          description = "Maximum randomized delay for each scheduled repair run.";
          example = "59sec";
        };
        message-to-matrix-id = mkOption {
          type = types.singleLineStr;
          description = "Enabled myOpt.message-to-matrix instance used for webhook and repair failure alerts.";
          example = "pancake-alerts";
        };
        squid.proxy-port = mkOption {
          type = types.port;
          description = "Loopback TCP port used inside this instance's network namespace to reach Squid.";
          example = 3131;
        };
        sops = {
          pancake-page-id = {
            sopsFile = mkOption {
              type = types.path;
            };
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier and YAML key path for the Pancake page ID.";
              example = "pancake-page-id";
            };
          };
          pancake-page-access-token = {
            sopsFile = mkOption {
              type = types.path;
            };
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier and YAML key path for the Pancake page access token.";
              example = "pancake-page-access-token";
            };
          };
          frappe-api-key = {
            sopsFile = mkOption {
              type = types.path;
            };
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier and YAML key path for the Frappe API key. The API account must be assigned the Sales Manager role and remain outside the Sales Hierarchy tree for unrestricted Lead visibility; it needs only Create, Read, and Write permissions on the configured DocType.";
              example = "frappe-api-key";
            };
          };
          frappe-api-secret = {
            sopsFile = mkOption {
              type = types.path;
            };
            key = mkOption {
              type = types.singleLineStr;
              description = "Required sops-nix secret identifier and YAML key path for the Frappe API secret. The API account must be assigned the Sales Manager role and remain outside the Sales Hierarchy tree for unrestricted Lead visibility; it needs only Create, Read, and Write permissions on the configured DocType.";
              example = "frappe-api-secret";
            };
          };
        };
        systemd-credential-names = {
          pancake-page-id = mkOption {
            type = types.singleLineStr;
            default = "${name}-pancake-page-id";
            description = "systemd credential name for the Pancake page ID.";
            example = "pancake-page-id";
          };
          pancake-page-access-token = mkOption {
            type = types.singleLineStr;
            default = "${name}-pancake-page-access-token";
            description = "systemd credential name for the Pancake page access token.";
            example = "pancake-page-access-token";
          };
          frappe-api-key = mkOption {
            type = types.singleLineStr;
            default = "${name}-frappe-api-key";
            description = "systemd credential name for the Frappe API key.";
            example = "frappe-api-key";
          };
          frappe-api-secret = mkOption {
            type = types.singleLineStr;
            default = "${name}-frappe-api-secret";
            description = "systemd credential name for the Frappe API secret.";
            example = "frappe-api-secret";
          };
          matrix-totp-secret = mkOption {
            type = types.singleLineStr;
            default = "${name}-matrix-totp-secret";
            description = "systemd credential name for the Message-to-Matrix TOTP secret.";
            example = "matrix-totp-secret";
          };
        };
        socketPath = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          default = "/run/pancake-to-frappe-crm-v16/${name}/webhook.sock";
          description = "Generated Unix socket path for the webhook server.";
          example = "/run/pancake-to-frappe-crm-v16-crm/webhook.sock";
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          default = name;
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
        squid-cfg = mkOption {
          type = types.anything;
          default = outerCfg.myOpt.squid.${cfg.squid-id};
          readOnly = true;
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
        pancake-url = mkOption {
          type = types.singleLineStr;
          default = "https://pages.fm/api/public_api/v2";
          readOnly = true;
          description = "Fixed HTTPS URL for the Pancake public API v2.";
        };
        doctype = mkOption {
          type = types.singleLineStr;
          default = "CRM Lead";
          readOnly = true;
          description = "Frappe CRM lead DocType.";
        };
        webhook-allowed-ips = mkOption {
          type = types.listOf types.singleLineStr;
          default = ["203.171.22.6"];
          readOnly = true;
          description = "Webhook source IP documented by Pancake: 203.171.22.6. https://developer.pancake.biz/openapi/webhook.yaml";
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    sops.secrets = mkMerge (
      mapAttrsToList (
        _: cfg:
          mapAttrs' (_: credential:
            nameValuePair credential.key {
              inherit (credential) sopsFile key;
              restartUnits =
                (optional cfg.webhook.enable cfg.serviceUnit)
                ++ (optional cfg.repair.enable cfg.repairServiceUnit);
            })
          cfg.sops
      )
      instances
      ++ mapAttrsToList (_: cfg: let
        matrix = matrixInstance cfg;
      in
        if matrix == null || !matrix.enable
        then {}
        else {
          ${matrix.sops.totp-secret-key}.restartUnits =
            (optional cfg.webhook.enable cfg.serviceUnit)
            ++ (optional cfg.repair.enable cfg.repairServiceUnit);
        })
      instances
    );

    systemd.sockets = mkMerge (mapAttrsToList (name: cfg: let
      endpoint = outerCfg.myOpt.sleep-on-idle.${cfg.sleep-on-idle-id}.endpoints.default;
      matrix = matrixInstance cfg;
      matrixEndpoint =
        if matrix == null || !matrix.enable
        then null
        else outerCfg.myOpt.sleep-on-idle.${matrix.sleep-on-idle-id}.endpoints.default;
    in
      optionalAttrs cfg.webhook.enable {
        ${endpoint.proxy.name}.socketConfig = {
          SocketMode = "0600";
          SocketUser = "root";
        };
      }
      // optionalAttrs (matrixEndpoint != null) {
        ${matrixEndpoint.proxy.name}.socketConfig = {
          SocketMode = "0666";
          SocketUser = "root";
        };
      })
    instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.sleep-on-idle-id} = {
          enable =
            if (cfg.webhook.enable)
            then true
            else (mkForce false);
          health-check.path = "/healthz/readiness";
          endpoints.default.origin.ip-socket = cfg.socketPath;
          set-cgroup-parent.systemd-services = [cfg.serviceName];
          set-cgroup-parent.oci-containers = [];
          set-cgroup-parent.nixos-containers = [];
        };
      })
      (filterAttrs (_: cfg: cfg.webhook.enable) instances));

    myOpt.proxy-compose = mkMerge (mapAttrsToList (name: cfg: {
        ${cfg.proxy-compose-id} = mkMerge [
          cfg.modules.proxy-compose
          {
            enable = cfg.webhook.enable;
            inherit (cfg) sleep-on-idle-id;
            modules = {
              caddy = mkForce {};
            };
          }
        ];
      })
      (filterAttrs (_: cfg: cfg.webhook.enable) instances));
  };
}
