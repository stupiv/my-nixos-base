# Frappe CRM note field

This standalone service module manages a latest-note field on CRM Lead and
CRM Deal for each selected Frappe v16 Compose instance. Configure each note
field as a named entry under `myOpt.frappe-crm-note-field`:

```nix
myOpt.frappe-crm-note-field = {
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
};
```

Each entry is enabled by default and can be disabled independently with
`enable = false;`. Disabling an entry stops managing its field but does not
remove custom fields or Server Scripts already created on the site. Its
`frappe-v16-compose-id` must name an enabled `myOpt.frappe-v16-compose`
instance whose `frappe.apps.crm` app is enabled. Each enabled note-field entry
must target a distinct Frappe migration container.

Set `frappe-v16-compose-id`, `field-name`, and `field-label` explicitly.
`field-name` must be a valid custom fieldname beginning with `custom_`.

The module does not add mounts or environment variables to the migration
container. It defines dedicated systemd one-shot services that each launch a
short-lived Podman container with the Frappe base image and the bench, site,
log, MariaDB, and Valkey mounts they need.

The pre-migration service waits for `<site>/.site-created`, then uninstalls
the legacy `frappe_compose_crm_note_column` app when present. The migration
container has a `Requires=`/`After=` dependency on that service. After the
migration container writes `<site>/.site-migrated`, the post-migration service
runs the field manager. All runtime containers (backend, frontend, websocket, scheduler, and
queue workers) have a `Requires=`/`After=` dependency on the post-migration
service, so a failure blocks application startup. Both one-shot services are
also added to the Frappe instance's existing
`myOpt.sleep-on-idle.<id>.set-cgroup-parent.systemd-services` membership,
using its configured `sleep-on-idle-id`. Their task containers therefore
share the same sleep/freeze lifecycle as the rest of the Frappe deployment.

The field manager creates or updates the system-generated Long Text fields,
backfills existing records, and manages two FCRM Note DocType Event Server
Scripts. Those scripts synchronize the complete plain-text content of the
newest note after a note is saved or deleted, including when a note is moved
between CRM records.

Writable mode is required to run these services. In read-only mode, they are
not started, so enabling the module does not install or update the fields
until a writable deployment runs.

The post-migration service uses `<site>/.crm-note-column-hash` to avoid
repeated backfills. Its fingerprint includes the current bench hash, the
configured field name and label, and the field-manager and post-migration
script hashes. Changing any of these inputs reruns reconciliation. Delete
this marker and restart
`frappe-crm-note-field-<name>-post-migrate.service` to force reconciliation
manually.

Server Scripts are disabled by default. The post-migration service enables
`server_script_enabled` in the bench-wide `common_site_config.json`. This
setting remains enabled after this module is disabled because other Server
Scripts on the bench may depend on it. Enabling Server Scripts permits users
with the appropriate permissions to create executable server-side scripts, so
only enable them on a bench whose sites and users are trusted. Read the
[Frappe Server Script documentation](https://docs.frappe.io/framework/user/en/desk/scripting/server-script).

The full note value is stored without truncation. The CRM list UI may visually
truncate a long cell, while the complete value remains in the field.

**Permissions:** synchronization uses `frappe.get_all`, which bypasses
Frappe user and record permissions. The copied value is visible to anyone who
can read the corresponding CRM record. Review this behavior if FCRM Note
visibility is more restrictive than access to CRM Leads or Deals.
