# Frappe CRM note field

This standalone service module manages a latest-note field on CRM Lead and
CRM Deal for one Frappe v16 Compose instance. Configure it independently from
the composition:

```nix
myOpt.frappe-crm-note-field = {
  enable = true;
  frappe-v16-compose-id = "crm";
  crm-note-column-label = "Latest Notes";
};
```

The selected `myOpt.frappe-v16-compose.crm` instance must be enabled and its
`frappe.apps.crm` app must be enabled. Set
`crm-note-column-label` explicitly. The database fieldname is configurable
through `crm-note-column-fieldname`, which defaults to
`custom_latest_notes`.

The module extends the selected composition's migration container. Before
`bench migrate`, its pre-migration hook uninstalls the legacy
`frappe_compose_crm_note_column` app when present. The app source remains
mounted for that uninstall hook. After migration, the post-migration hook
enables bench-wide Frappe Server Scripts and runs the field manager. It creates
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
