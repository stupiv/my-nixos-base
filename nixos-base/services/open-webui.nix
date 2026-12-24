{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  outerCfg = config;
  instances = filterAttrs (name: cfg: cfg.enable) outerCfg.myOpt.open-webui;
  envOptions = names: genAttrs names (_: mkOption {
    type = types.nullOr types.str;
    default = null;
  });
in {
  options.myOpt.open-webui = mkOption {
    default = {};
    type = types.attrsOf (types.submodule ({name, ...} @ innerArgs: let
      cfg = innerArgs.config;
    in {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
        };
        modules = {
          services.open-webui = mkOption {
            default = {};
            type = types.anything;
          };
          netns = mkOption {
            default = {};
            type = types.anything;
          };
          squid = mkOption {
            default = {};
            type = types.anything;
          };
        };
        database = mkOption {
          default = {};
          type = types.submodule {
            options = envOptions [
              "DATABASE_URL"
              "DATABASE_MIGRATION_URL"
              "DATABASE_TYPE"
              "DATABASE_USER"
              "DATABASE_PASSWORD"
              "DATABASE_HOST"
              "DATABASE_PORT"
              "DATABASE_NAME"
              "DATABASE_ENABLE_IAM_TOKEN_AUTH"
              "DATABASE_SCHEMA"
              "ENABLE_DB_MIGRATIONS"
              "DATABASE_POOL_SIZE"
              "DATABASE_POOL_MAX_OVERFLOW"
              "DATABASE_POOL_TIMEOUT"
              "DATABASE_POOL_RECYCLE"
              "DATABASE_ENABLE_SQLITE_WAL"
              "DATABASE_SQLITE_PRAGMA_SYNCHRONOUS"
              "DATABASE_SQLITE_PRAGMA_BUSY_TIMEOUT"
              "DATABASE_SQLITE_PRAGMA_CACHE_SIZE"
              "DATABASE_SQLITE_PRAGMA_TEMP_STORE"
              "DATABASE_SQLITE_PRAGMA_MMAP_SIZE"
              "DATABASE_SQLITE_PRAGMA_JOURNAL_SIZE_LIMIT"
              "DATABASE_USER_ACTIVE_STATUS_UPDATE_INTERVAL"
              "DATABASE_ENABLE_SESSION_SHARING"
            ];
          };
          description = "Open WebUI database environment variables, using their upstream names.";
        };
        sso = mkOption {
          default = {};
          type = types.submodule {
            options = envOptions [
              "WEBUI_URL"
              "ENABLE_OAUTH"
              "ENABLE_OAUTH_SIGNUP"
              "OAUTH_AUTO_REDIRECT"
              "ENABLE_OAUTH_PERSISTENT_CONFIG"
              "OAUTH_SUB_CLAIM"
              "OAUTH_MERGE_ACCOUNTS_BY_EMAIL"
              "OAUTH_UPDATE_PICTURE_ON_LOGIN"
              "OAUTH_UPDATE_NAME_ON_LOGIN"
              "OAUTH_UPDATE_EMAIL_ON_LOGIN"
              "ENABLE_OAUTH_EMAIL_FALLBACK"
              "ENABLE_OAUTH_ID_TOKEN_COOKIE"
              "ENABLE_OAUTH_TOKEN_EXCHANGE"
              "OAUTH_TOKEN_EXCHANGE_RATE_LIMIT"
              "OAUTH_TOKEN_EXCHANGE_RATE_LIMIT_WINDOW"
              "OAUTH_TOKEN_EXCHANGE_TRUSTED_CLIENT_IDS"
              "ENABLE_OAUTH_BACKCHANNEL_LOGOUT"
              "OAUTH_CLIENT_INFO_ENCRYPTION_KEY"
              "OAUTH_SESSION_TOKEN_ENCRYPTION_KEY"
              "OAUTH_MAX_SESSIONS_PER_USER"
              "OAUTH_REFRESH_TOKEN_INCLUDE_SCOPE"
              "OAUTH_TIMEOUT"
              "OAUTH_ACCESS_TOKEN_REQUEST_INCLUDE_CLIENT_ID"
              "OAUTH_AUTHORIZE_PARAMS"
              "OAUTH_PROVIDER_NAME"
              "OAUTH_ROLES_CLAIM"
              "OAUTH_CLIENT_ID"
              "OAUTH_CLIENT_SECRET"
              "OPENID_PROVIDER_URL"
              "OPENID_END_SESSION_ENDPOINT"
              "OPENID_REDIRECT_URI"
              "OAUTH_SCOPES"
              "OAUTH_TOKEN_ENDPOINT_AUTH_METHOD"
              "OAUTH_CODE_CHALLENGE_METHOD"
              "OAUTH_USERNAME_CLAIM"
              "OAUTH_EMAIL_CLAIM"
              "OAUTH_PICTURE_CLAIM"
              "OAUTH_GROUPS_CLAIM"
              "ENABLE_OAUTH_ROLE_MANAGEMENT"
              "ENABLE_OAUTH_GROUP_MANAGEMENT"
              "ENABLE_OAUTH_GROUP_CREATION"
              "OAUTH_GROUP_DEFAULT_SHARE"
              "OAUTH_BLOCKED_GROUPS"
              "OAUTH_ALLOWED_ROLES"
              "OAUTH_ADMIN_ROLES"
              "OAUTH_ROLES_SEPARATOR"
              "OAUTH_GROUPS_SEPARATOR"
              "OAUTH_ALLOWED_DOMAINS"
              "OAUTH_AUDIENCE"
              "GOOGLE_CLIENT_ID"
              "GOOGLE_CLIENT_SECRET"
              "GOOGLE_OAUTH_SCOPE"
              "GOOGLE_REDIRECT_URI"
              "GOOGLE_OAUTH_AUTHORIZE_PARAMS"
              "MICROSOFT_CLIENT_ID"
              "MICROSOFT_CLIENT_SECRET"
              "MICROSOFT_CLIENT_TENANT_ID"
              "MICROSOFT_OAUTH_SCOPE"
              "MICROSOFT_REDIRECT_URI"
              "MICROSOFT_CLIENT_LOGIN_BASE_URL"
              "MICROSOFT_CLIENT_PICTURE_URL"
              "GITHUB_CLIENT_ID"
              "GITHUB_CLIENT_SECRET"
              "GITHUB_CLIENT_SCOPE"
              "GITHUB_CLIENT_REDIRECT_URI"
              "FEISHU_CLIENT_ID"
              "FEISHU_CLIENT_SECRET"
              "FEISHU_OAUTH_SCOPE"
              "FEISHU_REDIRECT_URI"
              "SAML_IDP_METADATA_URL"
              "SAML_SP_ENTITY_ID"
              "SAML_SP_CERT"
              "SAML_SP_PRIVATE_KEY"
              "SAML_PROVIDER_NAME"
              "ENABLE_LDAP"
              "LDAP_SERVER_LABEL"
              "LDAP_SERVER_HOST"
              "LDAP_SERVER_PORT"
              "LDAP_ATTRIBUTE_FOR_MAIL"
              "LDAP_DEFAULT_EMAIL_DOMAIN"
              "LDAP_ATTRIBUTE_FOR_USERNAME"
              "LDAP_APP_DN"
              "LDAP_APP_PASSWORD"
              "LDAP_SEARCH_BASE"
              "LDAP_SEARCH_FILTER"
              "LDAP_USE_TLS"
              "LDAP_CA_CERT_FILE"
              "LDAP_VALIDATE_CERT"
              "LDAP_CIPHERS"
              "ENABLE_LDAP_GROUP_MANAGEMENT"
              "ENABLE_LDAP_GROUP_CREATION"
              "LDAP_ATTRIBUTE_FOR_GROUPS"
              "WEBUI_AUTH_TRUSTED_EMAIL_HEADER"
              "WEBUI_AUTH_TRUSTED_NAME_HEADER"
              "WEBUI_AUTH_TRUSTED_GROUPS_HEADER"
              "WEBUI_AUTH_TRUSTED_ROLE_HEADER"
              "ENABLE_SCIM"
              "SCIM_TOKEN"
              "SCIM_AUTH_PROVIDER"
            ];
          };
          description = "Open WebUI OAuth, OIDC, SAML, LDAP, trusted-header, and SCIM environment variables, using their upstream names.";
        };
        container.name = mkOption {
          type = types.singleLineStr;
          default = "open-webui-${name}";
        };
        netns-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        squid-id = mkOption {
          type = types.singleLineStr;
          default = name;
        };
        squid.proxy-port = mkOption {
          type = types.port;
        };
        sleep-on-idle-id = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
        };
        package = mkOption {
          type = types.package;
        };
        stateDir = mkOption {
          type = types.singleLineStr;
        };
        in-container.StateDirectory = mkOption {
          type = types.singleLineStr;
          default = "open-webui";
          readOnly = true;
        };
        in-container.serviceName = mkOption {
          type = types.singleLineStr;
          default = "open-webui";
          readOnly = true;
        };
        in-container.host = mkOption {
          type = types.singleLineStr;
          default = cfg.modules.services.open-webui.host or "127.0.0.1";
          readOnly = true;
        };
        in-container.port = mkOption {
          type = types.port;
        };
        sleep-on-idle-proxy.port = mkOption {
          type = types.port;
        };
      };
    }));
  };

  config = mkIf (instances != {}) (mkMerge [
    {
      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            privateUsers = mkForce "no";
          };
        })
        instances);
    } # See https://github.com/systemd/systemd/pull/41838
    {
      systemd.tmpfiles.rules = flatten (mapAttrsToList (name: cfg: [
          "d '${cfg.stateDir}' 0700 root root - -"
        ])
        instances);

      containers = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.container.name} = {
            ephemeral = true;
            autoStart = false;
            privateUsers = "pick";
            privateNetwork = false;
            extraFlags = [
              "--bind=${cfg.stateDir}:/var/lib/private/${cfg.in-container.StateDirectory}:rootidmap"
            ];
            config = {config, ...}: {
              nixpkgs.pkgs = pkgs;
              assertions = [
                {
                  assertion = config.systemd.services.${cfg.in-container.serviceName}.serviceConfig.DynamicUser == true;
                  message = "the open-webui unit's DynamicUser must be true because stateDir is bind-mounted to /var/lib/private/${cfg.in-container.StateDirectory}";
                }
                {
                  assertion = cfg.in-container.StateDirectory == config.systemd.services.${cfg.in-container.serviceName}.serviceConfig.StateDirectory;
                  message = "myOpt.open-webui.${name}.in-container.StateDirectory must equal the open-webui unit's StateDirectory";
                }
                {
                  assertion = config.services.open-webui.stateDir == "/var/lib/${cfg.in-container.StateDirectory}";
                  message = "services.open-webui.stateDir must be /var/lib/${cfg.in-container.StateDirectory}";
                }
              ];
              services.open-webui = mkMerge [
                cfg.modules.services.open-webui
                {
                  enable = true;
                  inherit (cfg) package;
                  inherit (cfg.in-container) port;
                  environment = filterAttrs (_: value: value != null) (cfg.database // cfg.sso);
                }
              ];
            };
          };
        })
        instances);

      myOpt.netns = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.netns-id} = mkMerge [
            cfg.modules.netns
            {
              enable = true;
              public-egress.ipv4.enable = false;
              public-egress.ipv6.enable = false;
              set-network-namespace = {
                systemd-services = [];
                systemd-sockets = [];
                oci-containers = [];
                nixos-containers = [cfg.container.name];
              };
            }
          ];
        })
        instances);

      myOpt.squid = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.squid-id} = mkMerge [
            cfg.modules.squid
            {
              enable = true;
              clients.${name}.modules.systemd-socket-proxyd = {
                inherit (cfg) netns-id sleep-on-idle-id;
                proxy.port = cfg.squid.proxy-port;
              };
              egress-restriction.fqdns = [
                "huggingface.co" # See https://huggingface.co/docs/hub/models-downloading
                ".hf.co" # See https://huggingface.co/docs/hub/models-downloading
              ];
            }
          ];
        })
        instances);

      myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg: {
          ${cfg.sleep-on-idle-id} = {
            endpoints.default = {
              readiness-check.path = "/ready";
              netns-id = cfg.netns-id;
              origin.ip-socket = "${cfg.in-container.host}:${toString cfg.in-container.port}";
              proxy.port = cfg.sleep-on-idle-proxy.port;
            };
            set-cgroup-parent.nixos-containers = [cfg.container.name];
          };
        })
        (filterAttrs (name: cfg: cfg.sleep-on-idle-id != null) instances));
    }
  ]);
}
