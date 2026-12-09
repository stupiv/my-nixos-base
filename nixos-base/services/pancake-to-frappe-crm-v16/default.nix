{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  hostFromUrl = url:
    let
      match = builtins.match "^https://([A-Za-z0-9.-]+)(/.*)?$" url;
    in
      if match == null then null else builtins.elemAt match 0;
  validEgressUrl = url: let
    host = hostFromUrl url;
    normalizedHost = if host == null then null else removeSuffix "." (toLower host);
  in
    normalizedHost != null && normalizedHost != "localhost" && builtins.match ".*[A-Za-z].*" host != null;
  matrixInstance = cfg:
    config.myOpt.message-to-matrix.${cfg.message-to-matrix-id} or null;
in {
  imports = [
    ./egress.nix
    ./webhook.nix
    ./readiness.nix
    ./repair.nix
    ./repair-timer.nix
  ];

  options.myOpt.pancake-to-frappe-crm-v16 = mkOption {
    description = "Pancake.vn to Frappe CRM v16 synchronization instances with Squid-restricted egress and Matrix error notifications.";
    example = literalExpression ''
      {
        crm = {
          enable = true;
          pancake-url = "https://pages.fm/api/public_api/v2";
          frappe-url = "https://crm.example.com";
          doctype = "CRM Lead";
          external-id-field = "custom_pancake_conversation_id";
          repair-interval = "*:0/5";
          webhook-allowed-ips = [ "203.171.22.6" ];
          message-to-matrix-id = "pancake-alerts";
          squid = {
            http-port = 3130;
            proxy-port = 3131;
          };
          modules.proxy-compose = {hostname = "pancake-sync.example.com";};
          sops.credentials.sopsFile = ./secrets/pancake-to-frappe-crm-v16.json;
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
          description = "HTTPS URL on port 443 with a DNS hostname for the Pancake public API v2.";
          example = "https://pages.fm/api/public_api/v2";
        };
        frappe-url = mkOption {
          type = types.singleLineStr;
          description = "HTTPS URL on port 443 with a DNS hostname for the Frappe CRM v16 site.";
          example = "https://crm.example.com";
        };
        doctype = mkOption {
          type = types.singleLineStr;
          description = "Frappe doctype used for synchronized leads.";
          example = "CRM Lead";
        };
        external-id-field = mkOption {
          type = types.singleLineStr;
          description = "Unique field on the Frappe doctype containing the Pancake conversation ID.";
          example = "custom_pancake_conversation_id";
        };
        repair-interval = mkOption {
          type = types.singleLineStr;
          description = "systemd calendar expression for the incremental repair run.";
          example = "*:0/5";
        };
        webhook-allowed-ips = mkOption {
          type = types.listOf types.singleLineStr;
          description = "Pancake source IPs or CIDRs accepted by the Caddy webhook route.";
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
        sops.credentials.sopsFile = mkOption {
          type = types.path;
          description = "SOPS-encrypted JSON file containing the Pancake page and Frappe API credentials.";
          example = literalExpression "./secrets/pancake-to-frappe-crm-v16.json";
        };
        serviceName = mkOption {
          type = types.singleLineStr;
          readOnly = true;
          description = "Generated systemd service prefix for this instance.";
          example = "pancake-to-frappe-crm-v16-crm";
        };
        stateDir = mkOption {
          type = types.strMatching "^/var/lib/.+[^/]$";
          readOnly = true;
          description = "Generated persistent directory for the synchronization cursor and state.";
          example = "/var/lib/pancake-to-frappe-crm-v16/crm";
        };
        socketPath = mkOption {
          type = types.strMatching "^/run/[^/]+/.+\\.sock$";
          readOnly = true;
          description = "Generated Unix socket path for the webhook server.";
          example = "/run/pancake-to-frappe-crm-v16-crm/webhook.sock";
        };
        credentialKey = mkOption {
          type = types.singleLineStr;
          readOnly = true;
          description = "Generated SOPS secret name for this instance's credentials.";
          example = "pancake-to-frappe-crm-v16/crm";
        };
        userName = mkOption {
          type = types.singleLineStr;
          readOnly = true;
          description = "Generated system user for this instance.";
          example = "p2f-crm";
        };
      };
    }));
  };

  config = mkIf (instances != {}) {
    assertions = flatten (mapAttrsToList (name: cfg: let
      matrix = matrixInstance cfg;
    in [
      {
        assertion = builtins.match "^[a-z0-9_-]{1,24}$" name != null;
        message = "myOpt.pancake-to-frappe-crm-v16 instance names must be 1 to 24 lowercase alphanumeric, underscore, or hyphen characters.";
      }
      {
        assertion = cfg.webhook-allowed-ips != [];
        message = "myOpt.pancake-to-frappe-crm-v16.${name}.webhook-allowed-ips must not be empty.";
      }
      {
        assertion = validEgressUrl cfg.pancake-url;
        message = "myOpt.pancake-to-frappe-crm-v16.${name}.pancake-url must be HTTPS on port 443 with a DNS hostname outside localhost.";
      }
      {
        assertion = validEgressUrl cfg.frappe-url;
        message = "myOpt.pancake-to-frappe-crm-v16.${name}.frappe-url must be HTTPS on port 443 with a DNS hostname outside localhost.";
      }
      {
        assertion = matrix != null && matrix.enable;
        message = "myOpt.pancake-to-frappe-crm-v16.${name}.message-to-matrix-id must name an instances myOpt.message-to-matrix instance.";
      }
      {
        assertion = !(config.myOpt.netns.${cfg.serviceName}.public-egress.ipv4.enable or false)
          && !(config.myOpt.netns.${cfg.serviceName}.public-egress.ipv6.enable or false);
        message = "myOpt.pancake-to-frappe-crm-v16.${name} must not enable direct public egress in its network namespace; outbound HTTPS must use Squid.";
      }
    ]) instances);

    myOpt.pancake-to-frappe-crm-v16 = mapAttrs (name: _: {
      serviceName = "pancake-to-frappe-crm-v16-${name}";
      stateDir = "/var/lib/pancake-to-frappe-crm-v16/${name}";
      socketPath = "/run/pancake-to-frappe-crm-v16-${name}/webhook.sock";
      credentialKey = "pancake-to-frappe-crm-v16/${name}";
      userName = "p2f-${name}";
    }) instances;

    sops.secrets = mkMerge (
      mapAttrsToList (name: cfg: {
        ${cfg.credentialKey} = {
          sopsFile = cfg.sops.credentials.sopsFile;
          format = "json";
          key = "";
          restartUnits = [
            "${cfg.serviceName}.service"
            "${cfg.serviceName}-repair.service"
          ];
        };
      }) instances
      ++ mapAttrsToList (_: cfg: let
        matrix = matrixInstance cfg;
      in
        if matrix == null || !matrix.enable
        then {}
        else {
          ${matrix.sops.totp-secret-key}.restartUnits = [
            "${cfg.serviceName}.service"
            "${cfg.serviceName}-repair.service"
          ];
        }) instances
    );

    systemd.sockets = mkMerge (mapAttrsToList (name: cfg: let
      endpoint = config.myOpt.sleep-on-idle.${cfg.serviceName}.endpoints.default;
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
          SocketMode = "0660";
          SocketUser = "root";
          SocketGroup = "caddy";
        };
      }) instances);

    myOpt.proxy-compose = mkMerge (mapAttrsToList (name: cfg: {
      ${cfg.serviceName} = mkMerge [
        cfg.modules.proxy-compose
        {
          enable = true;
          sleep-on-idle-id = cfg.serviceName;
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
    }) instances);
  };
}
