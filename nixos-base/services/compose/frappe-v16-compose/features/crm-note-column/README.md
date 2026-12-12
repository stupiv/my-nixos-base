# CRM note column

Enable this feature for a Frappe v16 Compose instance with
`myOpt.frappe-v16-compose.<instance>.features.crm-note-column = true;`.
The CRM app must also be enabled. Set
`myOpt.frappe-v16-compose.<instance>.crm-note-column-label` explicitly to
the text shown in the CRM Lead and CRM Deal forms and list views. The database
fieldname is configured separately with
`crm-note-column-fieldname`, which defaults to `custom_latest_notes`.

For example:

```nix
myOpt.frappe-v16-compose.crm = {
  features.crm-note-column = true;
  crm-note-column-label = "Latest Notes";
};
```

The feature creates read-only Long Text custom fields and two FCRM Note
DocType Event Server Scripts. The scripts synchronize the complete plain-text
content of the newest note after a note is saved or deleted, including when a
note is moved between CRM records. The post-migration hook backfills existing
records. While disabled, no hooks or app files are mounted.

The pre-migration hook uninstalls the legacy
`frappe_compose_crm_note_column` app before `bench migrate`, while its source
is temporarily mounted so its uninstall hook can run. The post-migration hook
then installs the Server Scripts and manages the custom fields. When the
feature is not enabled, its hooks and app files are not mounted. Read-only
mode skips these hooks, so enable or migrate the feature in writable mode.

Server Scripts are disabled by default. The migration hook enables
`server_script_enabled` in the bench-wide `common_site_config.json`. This
setting remains enabled after the feature is disabled because other Server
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
