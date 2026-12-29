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

The module extends the selected composition's migration container. Before
`bench migrate`, its pre-migration hook uninstalls the legacy
`frappe_compose_crm_note_column` app when present. The app source remains
mounted for that uninstall hook. After migration, the post-migration hook
enables bench-wide Frappe Server Scripts and invokes
`env/bin/python /opt/crm_note_field.py "$SITE"` directly (rather than
`bench --site "$SITE" execute`, because `frappe.get_attr()` rejects modules
that are not installed Frappe apps and falls back to `eval()`). `main()` in
`crm_note_field.py` changes into `sites`, initializes and connects Frappe,
runs `manage()`, commits on success, and destroys the request context in
`finally:`. Active manager paths, environment variables (`CRM_NOTE_FIELD_*`),
and the `sites/<site>/.crm-note-field-hash` marker use the `field` naming
convention; `MANAGED_MARKER` and `SERVER_SCRIPT_NAMES` stay unchanged to
recognize Server Scripts created on existing sites. The field manager creates
or updates the system-generated Long Text fields, backfills existing records,
and manages two FCRM Note DocType Event Server Scripts. Those scripts
synchronize the complete plain-text content of the newest note after a note is
saved or deleted, including when a note is moved between CRM records.

Writable mode is required to run these hooks. In read-only mode, Frappe skips
the migration container's writable tasks, so enabling the module does not
install or update the fields until a writable deployment runs.

Server Scripts are disabled by default. The migration hook enables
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


## Legacy app retained for migration

The `frappe_compose_crm_note_column` package remains only to uninstall existing legacy installations during migration. Its app source stays mounted for the pre-migration uninstall hook; the active field manager is implemented through Frappe Server Scripts and uses `myOpt.frappe-crm-note-field.<name>.field-name`.

## General guidance

See [Service module development](service-module-development.md), [Nix module development](nix-module-development.md), and [Validation](validation.md) for the general implementation workflow and checks.
