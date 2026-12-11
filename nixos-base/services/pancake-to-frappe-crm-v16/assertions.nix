{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) (config.myOpt.pancake-to-frappe-crm-v16 or {});
  inherit (pkgs.myLib) hostFromUrl;
  validEgressUrl = url: let
    host = hostFromUrl url;
    normalizedHost =
      if host == null
      then null
      else removeSuffix "." (toLower host);
  in
    normalizedHost != null && normalizedHost != "localhost" && builtins.match ".*[A-Za-z].*" host != null;
  matrixInstance = cfg:
    config.myOpt.message-to-matrix.${cfg.message-to-matrix-id} or null;
in {
  config = mkIf (instances != {}) {
    assertions = flatten (mapAttrsToList (name: cfg: let
        matrix = matrixInstance cfg;
        cloudflared = cfg.modules.proxy-compose.modules.cloudflared or {};
        proxyCompose = config.myOpt.proxy-compose.${cfg.proxy-compose-id} or {};
        credentialNames = attrValues cfg.systemd-credential-names;
        sopsCredentials = attrValues (removeAttrs cfg.sops.credentials ["sopsFile"]);
        sopsSecretKeys = map (credential: credential.key) sopsCredentials;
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
          assertion = proxyCompose.enable or false;
          message = "myOpt.pancake-to-frappe-crm-v16.${name} must enable its proxy-compose instance.";
        }
        {
          assertion = proxyCompose.cloudflared.enable or false;
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.proxy-compose-id must configure Cloudflared in proxy-compose to publish the webhook.";
        }
        {
          assertion = (cloudflared.tunnel-id or "") != "";
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.modules.proxy-compose.modules.cloudflared.tunnel-id must name the Cloudflare Tunnel used to publish the webhook.";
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
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.message-to-matrix-id must name an enabled myOpt.message-to-matrix instance.";
        }
        {
          assertion = all (key: key != "") sopsSecretKeys;
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.sops.credentials.*.key must contain four non-empty sops-nix secret identifiers and YAML key paths.";
        }
        {
          assertion = matrix == null || !(elem matrix.sops.totp-secret-key sopsSecretKeys);
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.sops.credentials.*.key must not reuse the Message-to-Matrix TOTP secret identifier.";
        }
        {
          assertion = all (credential: builtins.match "^[A-Za-z0-9_.-]+$" credential != null) credentialNames
            && length (unique credentialNames) == length credentialNames;
          message = "myOpt.pancake-to-frappe-crm-v16.${name}.systemd-credential-names must contain unique systemd credential file names without path separators.";
        }
        {
          assertion =
            !(config.myOpt.netns.${cfg.netns-id}.public-egress.ipv4.enable or false)
            && !(config.myOpt.netns.${cfg.netns-id}.public-egress.ipv6.enable or false);
          message = "myOpt.pancake-to-frappe-crm-v16.${name} must not enable direct public egress in its network namespace; outbound HTTPS must use Squid.";
        }
      ])
      instances
      ++ [
        {
          assertion =
            let
              allSopsSecretKeys = flatten (mapAttrsToList (_: cfg: map (credential: credential.key) (attrValues (removeAttrs cfg.sops.credentials ["sopsFile"]))) instances);
            in
            length (unique allSopsSecretKeys) == length allSopsSecretKeys;
          message = "Each enabled myOpt.pancake-to-frappe-crm-v16 instance must use globally unique sops-nix secret identifiers.";
        }
      ]);
  };
}
