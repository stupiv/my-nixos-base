{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable && (cfg.features.crm-note-column or false)) config.myOpt.frappe-v16-compose;
in {
  config = mkIf (instances != {}) {
    assertions = mapAttrsToList (name: cfg: {
      assertion = cfg.crm-note-column-label != null && cfg.crm-note-column-label != "";
      message = "myOpt.frappe-v16-compose.${name}.crm-note-column-label must be explicitly set when features.crm-note-column is enabled.";
    }) instances;

    virtualisation.oci-containers.containers = mkMerge (mapAttrsToList (_: cfg: {
      ${cfg.frappe.migrate.containerName} = {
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
          CRM_NOTE_COLUMN_LABEL = cfg.crm-note-column-label;
        };
      };
    }) instances);
  };
}