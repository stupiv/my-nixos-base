{
  config,
  lib,
  pkgs,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) config.myOpt.frappe-crm-note-field;

  frappe-compose = cfg:
    config.myOpt.frappe-v16-compose.${cfg.frappe-v16-compose-id} or {};

  frappe-config = cfg: (frappe-compose cfg).frappe or {};
  crm-app = cfg: ((frappe-config cfg).apps or {}).crm or {};
  migrate-container-name = cfg: ((frappe-config cfg).migrate or {}).containerName or null;

  in-container-bench-dir = "/home/frappe/frappe-bench";
  in-container-sites-dir = "${in-container-bench-dir}/sites";
  in-container-mariadb-socket-dir = "/run/mysqld";
  in-container-valkey-cache-socket-dir = "/run/valkey-cache";
  in-container-valkey-queue-socket-dir = "/run/valkey-queue";
  assets-path = "/sites/assets";

  wait-for-marker = id: marker-path:
    pkgs.writeShellScript "frappe-crm-note-field-wait-${id}" ''
      set -euo pipefail
      marker=${escapeShellArg marker-path}
      for ((attempt = 0; attempt < 3600; attempt++)); do
        if [ -f "$marker" ]; then
          exit 0
        fi
        ${pkgs.coreutils}/bin/sleep 1
      done
      echo "Timed out waiting for $marker" >&2
      exit 1
    '';

  run-script-container = name: compose: phase: script: extra-volumes: extra-environment:
    let
      frappe = compose.frappe;
      mariadb-socket = "${in-container-mariadb-socket-dir}/${builtins.baseNameOf compose.mariadb-cfg.socket-path}";
      valkey-cache-socket = "${in-container-valkey-cache-socket-dir}/${builtins.baseNameOf compose.valkey.cache.socket-path}";
      valkey-queue-socket = "${in-container-valkey-queue-socket-dir}/${builtins.baseNameOf compose.valkey.queue.socket-path}";
      volumes = [
        "${frappe.benchDir}:${in-container-bench-dir}:O"
        "${frappe.benchDir}${assets-path}:${in-container-bench-dir}${assets-path}:ro"
        "${frappe.sitesDir}:${in-container-sites-dir}:rw"
        "${frappe.logsDir}:${in-container-bench-dir}/logs:rw"
        "${builtins.dirOf compose.mariadb-cfg.socket-path}:${in-container-mariadb-socket-dir}:ro"
        "${builtins.dirOf compose.valkey.cache.socket-path}:${in-container-valkey-cache-socket-dir}:ro"
        "${builtins.dirOf compose.valkey.queue.socket-path}:${in-container-valkey-queue-socket-dir}:ro"
      ] ++ extra-volumes;
      environment = {
        SITE = frappe.siteName;
        MARIADB_SOCKET = mariadb-socket;
        VALKEY_CACHE_SOCKET = valkey-cache-socket;
        VALKEY_QUEUE_SOCKET = valkey-queue-socket;
      } // extra-environment;
      args = [
        "--rm"
        "--replace"
        "--pull=never"
        "--cgroups=enabled"
        "--sdnotify=ignore"
        "--name=${name}-crm-note-field-${phase}"
        "--network=none"
        "--user=frappe"
        "--workdir=${in-container-bench-dir}"
        "--group-add=0"
        "--tmpfs=${in-container-bench-dir}/config:rw,mode=0770"
        "--cap-drop=ALL"
        "--security-opt=no-new-privileges"
        "--pids-limit=2048"
      ]
      ++ map (volume: "--volume=${volume}") volumes
      ++ mapAttrsToList (key: value: "--env=${key}=${value}") environment
      ++ [
        "--entrypoint=bash"
        frappe.base.image
        script
      ];
    in
      pkgs.writeShellScript "frappe-crm-note-field-${name}-${phase}" ''
        exec ${config.virtualisation.podman.package}/bin/podman run \
          ${escapeShellArgs args}
      '';
in {
  options.myOpt.frappe-crm-note-field = mkOption {
    default = {};
    description = "Named latest-note fields managed on Frappe CRM Lead and Deal records.";
    example = literalExpression ''
      {
        production = {
          frappe-v16-compose-id = "production";
          field-name = "custom_latest_notes";
          field-label = "Latest Notes";
        };
        staging = {
          frappe-v16-compose-id = "staging";
          field-name = "custom_pancake_notes";
          field-label = "Latest Pancake Notes";
        };
      }
    '';
    type = types.attrsOf (types.submodule {
      options = {
        enable = mkOption {
          type = types.bool;
          default = true;
          example = false;
          description = "Enable this CRM note field instance.";
        };
        frappe-v16-compose-id = mkOption {
          type = types.singleLineStr;
          example = "production";
          description = "Name of the myOpt.frappe-v16-compose instance this note field belongs to.";
        };
        field-name = mkOption {
          type = types.strMatching "^custom_[a-z0-9_]+$";
          example = "custom_pancake_notes";
          description = "Database fieldname used for the latest-note column on CRM Lead and CRM Deal.";
        };
        field-label = mkOption {
          type = types.singleLineStr;
          example = "Latest Notes";
          description = "Required GUI label for the CRM note column on CRM Lead and CRM Deal.";
        };
      };
    });
  };

  config = mkIf (instances != {}) {
    assertions = concatLists (mapAttrsToList (name: cfg:
      let
        compose = frappe-compose cfg;
        containerName = migrate-container-name cfg;
        targetContainerNames = map migrate-container-name (attrValues instances);
      in [
        {
          assertion = compose.enable or false;
          message = "myOpt.frappe-crm-note-field.${name}.frappe-v16-compose-id must name an enabled myOpt.frappe-v16-compose instance.";
        }
        {
          assertion = (crm-app cfg).enable or false;
          message = "myOpt.frappe-crm-note-field.${name} requires the selected Frappe v16 Compose instance to enable the CRM app.";
        }
        {
          assertion = containerName != null;
          message = "myOpt.frappe-crm-note-field.${name} must target a Frappe v16 Compose instance with a migration container.";
        }
        {
          assertion = containerName == null || length (filter (other: other == containerName) targetContainerNames) == 1;
          message = "Each enabled myOpt.frappe-crm-note-field instance must target a distinct Frappe migration container.";
        }
        {
          assertion = cfg.field-label != "";
          message = "myOpt.frappe-crm-note-field.${name}.field-label must not be empty.";
        }
      ])
      instances);

    systemd.services = mkMerge (mapAttrsToList (name: cfg:
      let
        compose = frappe-compose cfg;
      in
        if !(compose.enable or false) || ((compose.frappe or {}).readOnlyMode or false)
        then {}
        else
          let
            frappe = compose.frappe;
            create-site-service = "${config.virtualisation.oci-containers.containers.${frappe.create-site.containerName}.serviceName}.service";
            migrate-service-name = config.virtualisation.oci-containers.containers.${frappe.migrate.containerName}.serviceName;
            migrate-service = "${migrate-service-name}.service";
            runtime-service-names = map (container-name:
              config.virtualisation.oci-containers.containers.${container-name}.serviceName
            ) [
              frappe.frontend.containerName
              frappe.backend.containerName
              frappe.websocket.containerName
              frappe.scheduler.containerName
              frappe.queue-long.containerName
              frappe.queue-short.containerName
            ];
            pre-service-name = "frappe-crm-note-field-${name}-pre-migrate";
            pre-service = "${pre-service-name}.service";
            post-service-name = "frappe-crm-note-field-${name}-post-migrate";
            post-service = "${post-service-name}.service";
            note-field-hash = builtins.hashString "sha256" (builtins.toJSON {
              field-name = cfg.field-name;
              field-label = cfg.field-label;
              manager = builtins.hashFile "sha256" ./crm_note_column.py;
              post-migrate = builtins.hashFile "sha256" ./post-migrate.sh;
              bench-spec = {
                inherit (frappe) branch;
                base-tag = frappe.base.tag;
                build-tag = frappe.build.tag;
                apps = builtins.readFile compose.appsJson;
              };
            });
            site-created-marker = "${frappe.sitesDir}/${frappe.siteName}/.site-created";
            site-migrated-marker = "${frappe.sitesDir}/${frappe.siteName}/.site-migrated";
            pre-container = run-script-container name compose "pre-migrate" "/opt/pre-migrate.sh" [
              "${./app}:/opt/frappe_compose_crm_note_column:ro"
              "${./pre-migrate.sh}:/opt/pre-migrate.sh:ro"
              "${../compose/frappe-v16-compose/check-migrate-dependencies.py}:/opt/check-migrate-dependencies.py:ro"
            ] {
              PYTHONPATH = "/opt:/opt/frappe_compose_crm_note_column";
            };
            post-container = run-script-container name compose "post-migrate" "/opt/post-migrate.sh" [
              "${./crm_note_column.py}:/opt/crm_note_column.py:ro"
              "${./post-migrate.sh}:/opt/post-migrate.sh:ro"
              "${frappe.bench-hash-path}:/opt/bench-hash:ro"
            ] {
              PYTHONPATH = "/opt";
              CRM_NOTE_COLUMN_ENABLED = "1";
              CRM_NOTE_COLUMN_FIELDNAME = cfg.field-name;
              CRM_NOTE_COLUMN_LABEL = cfg.field-label;
              CRM_NOTE_COLUMN_HASH = note-field-hash;
              BENCH_HASH_FILE = "/opt/bench-hash";
            };
          in {
            ${pre-service-name} = {
              requires = [create-site-service];
              after = [create-site-service];
              path = [pkgs.coreutils];
              partOf = [migrate-service];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                Delegate = true;
                TimeoutStartSec = "75min";
                ExecStartPre = [
                  (toString (wait-for-marker "${name}-site-created" site-created-marker))
                ];
                ExecStart = pre-container;
              };
            };

            ${migrate-service-name} = {
              requires = [pre-service];
              after = [pre-service];
              wants = [post-service];
            };

            ${post-service-name} = {
              requires = [migrate-service];
              after = [migrate-service];
              partOf = [migrate-service];
              path = [pkgs.coreutils];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                Delegate = true;
                TimeoutStartSec = "75min";
                ExecStartPre = [
                  (toString (wait-for-marker "${name}-site-migrated" site-migrated-marker))
                ];
                ExecStart = post-container;
              };
            };

          } // genAttrs runtime-service-names (_: {
            requires = [post-service];
            after = [post-service];
            partOf = [post-service];
          })) instances);

    myOpt.sleep-on-idle = mkMerge (mapAttrsToList (name: cfg:
      let compose = frappe-compose cfg;
      in
        if (compose.enable or false) && !((compose.frappe or {}).readOnlyMode or false)
        then {
          ${compose.sleep-on-idle-id}.set-cgroup-parent.systemd-services = [
            "frappe-crm-note-field-${name}-pre-migrate"
            "frappe-crm-note-field-${name}-post-migrate"
          ];
        }
        else {})
      instances);
  };
}
