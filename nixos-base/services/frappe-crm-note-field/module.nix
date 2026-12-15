{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) config.myOpt.frappe-crm-note-field;

  frappe-compose = cfg:
    if cfg.frappe-v16-compose-id == null
    then {}
    else config.myOpt.frappe-v16-compose.${cfg.frappe-v16-compose-id} or {};

  frappe-config = cfg: (frappe-compose cfg).frappe or {};
  crm-app = cfg: ((frappe-config cfg).apps or {}).crm or {};
  migrate-container-name = cfg: ((frappe-config cfg).migrate or {}).containerName or null;
in {
  options.myOpt.frappe-crm-note-field = mkOption {
    default = {};
    description = "Named latest-note fields managed on Frappe CRM Lead and Deal records.";
    example = literalExpression ''
      {
        production = {
          frappe-v16-compose-id = "production";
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
          type = types.nullOr types.singleLineStr;
          default = null;
          example = "production";
          description = "Name of the myOpt.frappe-v16-compose instance whose migration container manages this note field.";
        };
        field-name = mkOption {
          type = types.strMatching "^custom_[a-z0-9_]+$";
          default = "custom_latest_notes";
          example = "custom_pancake_notes";
          description = "Database fieldname used for the latest-note column on CRM Lead and CRM Deal.";
        };
        field-label = mkOption {
          type = types.nullOr types.singleLineStr;
          default = null;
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
          assertion = cfg.frappe-v16-compose-id != null && (compose.enable or false);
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
          assertion = cfg.field-label != null && cfg.field-label != "";
          message = "myOpt.frappe-crm-note-field.${name}.field-label must be explicitly set.";
        }
      ])
      instances);

    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (_: cfg:
      let
        containerName = migrate-container-name cfg;
      in
        if containerName == null
        then {}
        else {
          ${containerName} = {
            volumes = mkAfter [
              "${./app}:/opt/frappe_compose_crm_note_column:ro"
              "${./crm_note_column.py}:/opt/crm_note_column.py:ro"
              "${./pre-migrate.sh}:/opt/pre-migrate-crm-note-column.sh:ro"
              "${./post-migrate.sh}:/opt/post-migrate-crm-note-column.sh:ro"
            ];
            environment = {
              PYTHONPATH = "/opt";
              CRM_NOTE_COLUMN_ENABLED = "1";
              CRM_NOTE_COLUMN_FIELDNAME = cfg.field-name;
              CRM_NOTE_COLUMN_LABEL =
                if cfg.field-label == null
                then ""
                else cfg.field-label;
            };
          };
        })
      instances);
  };
}
