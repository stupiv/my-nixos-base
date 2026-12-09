{
  config,
  lib,
  ...
}:
with lib; let
  instances = filterAttrs (_: cfg: cfg.enable) config.myOpt.frappe-v16-compose;
  appName = "frappe_compose_crm_note_column";
  appDir = "/home/frappe/frappe-bench/apps/${appName}";
  appVolume = "${./app}:${appDir}:ro";
  containersFor = cfg:
    map (containerName: {
      ${containerName} = {
        volumes = mkAfter [appVolume];
        environment = {
          PYTHONPATH = appDir;
          CRM_NOTE_COLUMN_FIELDNAME = cfg.crm-note-column-fieldname;
        };
      };
    }) cfg.oci-containers
    ++ [
      {
        ${cfg.frappe.migrate.containerName} = {
          volumes = mkAfter ["${./post-migrate.sh}:/opt/post-migrate-crm-note-column.sh:ro"];
          environment = {
            CRM_NOTE_COLUMN_ENABLED =
              if (cfg.features.crm-note-column or false) then "1" else "0";
            CRM_NOTE_COLUMN_FIELDNAME = cfg.crm-note-column-fieldname;
          };
        };
      }
    ];
in {
  config = mkIf (instances != {}) {
    assertions = mapAttrsToList (name: cfg: {
      assertion = !(cfg.features.crm-note-column or false)
        || (builtins.hasAttr "crm" cfg.frappe.apps && cfg.frappe.apps.crm.enable);
      message = "myOpt.frappe-v16-compose.${name}.features.crm-note-column requires the CRM app to be instances.";
    }) instances;

    virtualisation.oci-containers.containers = mkMerge (
      concatLists (mapAttrsToList (_: cfg: containersFor cfg) instances)
    );
  };
}
