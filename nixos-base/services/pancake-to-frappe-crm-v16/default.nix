{ config, lib, ... }:
with lib;
let
  enabled = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or { });
in
{
  imports = [
    ./webhook.nix
    ./readiness.nix
    ./repair.nix
    ./repair-timer.nix
  ];

  options.myOpt.pancake-to-frappe-crm-v16 = mkOption {
    description = "Pancake.vn to Frappe CRM v16 synchronization instances.";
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
          modules.proxy-compose.hostname = "pancake-sync.example.com";
          sops.credentials.sopsFile = ./secrets/pancake-to-frappe-crm-v16.json;
        };
      }
    '';
    type = types.attrsOf (types.submodule ({ ... }: {
      options = {
        enable = mkOption {
          type = types.bool;
          description = "Enable this one-way Pancake to Frappe CRM synchronization instance.";
          example = true;
        };
        pancake-url = mkOption {
          type = types.singleLineStr;
          description = "Pancake public API v2 base URL.";
          example = "https://pages.fm/api/public_api/v2";
        };
        frappe-url = mkOption {
          type = types.singleLineStr;
          description = "Base URL of the Frappe CRM v16 site.";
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
          example = [ "203.171.22.6" ];
        };
        modules.proxy-compose = mkOption {
          type = types.anything;
          description = "Proxy-compose host configuration; Caddy is required and Cloudflared is disabled for this route.";
          example = { hostname = "pancake-sync.example.com"; };
        };
        sops.credentials.sopsFile = mkOption {
          type = types.path;
          description = "SOPS-encrypted JSON file containing the Pancake and Frappe API IDs and keys.";
          example = literalExpression "./secrets/pancake-to-frappe-crm-v16.json";
        };
      };
    }));
  };

  config = mkIf (enabled != { }) {
    assertions = flatten (mapAttrsToList (name: cfg: [
      {
        assertion = builtins.match "^[a-z0-9_-]{1,24}$" name != null;
        message = "myOpt.pancake-to-frappe-crm-v16 instance names must be 1 to 24 lowercase alphanumeric, underscore, or hyphen characters.";
      }
      {
        assertion = cfg.webhook-allowed-ips != [ ];
        message = "myOpt.pancake-to-frappe-crm-v16.${name}.webhook-allowed-ips must not be empty.";
      }
    ]) enabled);

    sops.secrets = mkMerge (mapAttrsToList (name: cfg:
      let
        instance = import ./instance.nix name;
      in
      {
        ${instance.credentialKey} = {
          sopsFile = cfg.sops.credentials.sopsFile;
          format = "json";
          key = "";
          restartUnits = [
            "${instance.serviceName}.service"
            "${instance.serviceName}-repair.service"
          ];
        };
      }) enabled);

    systemd.sockets = mkMerge (mapAttrsToList (name: _:
      let
        instance = import ./instance.nix name;
        endpoint = config.myOpt.sleep-on-idle.${instance.serviceName}.endpoints.default;
      in {
        ${endpoint.proxy.name}.socketConfig = {
          SocketMode = "0660";
          SocketUser = "root";
          SocketGroup = "caddy";
        };
      }) enabled);

    myOpt.proxy-compose = mkMerge (mapAttrsToList (name: cfg:
      let
        instance = import ./instance.nix name;
      in
      {
        ${instance.serviceName} = mkMerge [
          cfg.modules.proxy-compose
          {
            enable = true;
            sleep-on-idle-id = instance.serviceName;
            modules = {
              cloudflared = mkForce { };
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
                endpoints.default.origin.ip-socket = instance.socketPath;
                set-cgroup-parent.systemd-services = [ instance.serviceName ];
                set-cgroup-parent.oci-containers = [ ];
                set-cgroup-parent.nixos-containers = [ ];
              };
            };
          }
        ];
      }
    ) enabled);
  };
}
