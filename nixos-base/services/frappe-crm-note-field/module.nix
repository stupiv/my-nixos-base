{
  config,
  lib,
  ...
}:
with lib; let
  cfg = config.myOpt.frappe-crm-note-field;
  frappeCompose =
    if cfg.frappe-v16-compose-id == null
    then {}
    else config.myOpt.frappe-v16-compose.${cfg.frappe-v16-compose-id} or {};
  frappeConfig = frappeCompose.frappe or {};
  crmApp = (frappeConfig.apps or {}).crm or {};
  migrateContainerName = (frappeConfig.migrate or {}).containerName or null;
  composeEnabled = frappeCompose.enable or false;
in {
  options.myOpt.frappe-crm-note-field = {
    enable = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = "Manage the latest FCRM Note field on CRM Leads and Deals in a Frappe v16 Compose instance.";
    };
    frappe-v16-compose-id = mkOption {
      type = types.nullOr types.singleLineStr;
      default = null;
      example = "crm";
      description = "Name of the myOpt.frappe-v16-compose instance whose migration container manages the CRM note field.";
    };
    crm-note-column-fieldname = mkOption {
      type = types.strMatching "^custom_[a-z0-9_]+$";
      default = "custom_latest_notes";
      example = "custom_pancake_notes";
      description = "Database fieldname used for the latest-note column on CRM Lead and CRM Deal.";
    };
    crm-note-column-label = mkOption {
      type = types.nullOr types.singleLineStr;
      default = null;
      example = "Latest Notes";
      description = "Required GUI label for the CRM note column on CRM Lead and CRM Deal.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.frappe-v16-compose-id != null && composeEnabled;
        message = "myOpt.frappe-crm-note-field.frappe-v16-compose-id must name an enabled myOpt.frappe-v16-compose instance.";
      }
      {
        assertion = crmApp.enable or false;
        message = "myOpt.frappe-crm-note-field requires the selected Frappe v16 Compose instance to enable the CRM app.";
      }
      {
        assertion = cfg.crm-note-column-label != null && cfg.crm-note-column-label != "";
        message = "myOpt.frappe-crm-note-field.crm-note-column-label must be explicitly set when the module is enabled.";
      }
    ];

    virtualisation.oci-containers.containers =
      if composeEnabled && migrateContainerName != null
      then {
        ${migrateContainerName} = {
          volumes = mkAfter [
            "${./app}:/opt/frappe_compose_crm_note_column:ro"
            "${./crm_note_column.py}:/opt/crm_note_column.py:ro"
            "${./pre-migrate.sh}:/opt/pre-migrate-crm-note-column.sh:ro"
            "${./post-migrate.sh}:/opt/post-migrate-crm-note-column.sh:ro"
          ];
          environment = {
            PYTHONPATH = "/opt";
            CRM_NOTE_COLUMN_ENABLED = "1";
            CRM_NOTE_COLUMN_FIELDNAME = cfg.crm-note-column-fieldname;
            CRM_NOTE_COLUMN_LABEL =
              if cfg.crm-note-column-label == null
              then ""
              else cfg.crm-note-column-label;
          };
        };
      }
      else {};
  };
}
