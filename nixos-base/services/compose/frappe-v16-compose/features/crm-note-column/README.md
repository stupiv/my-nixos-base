# CRM note column

Enable this feature for a Frappe v16 Compose instance with
`myOpt.frappe-v16-compose.<instance>.features.crm-note-column = true;`.
The CRM app must also be enabled. The fieldname can be selected with
`myOpt.frappe-v16-compose.<instance>.crm-note-column-fieldname`, which must
start with `custom_` and defaults to `custom_latest_notes`.

The feature installs a small Frappe app at runtime and adds read-only Long
Text fields using the configured fieldname to CRM Lead and CRM Deal. Each
field contains the complete plain-text content of the newest FCRM Note for
that record; the feature does not truncate it to a preview length. The CRM
list UI may visually truncate a long cell, while the full value remains in the
field.

The app source is mounted read-only from the Nix store into the bench
containers and added to `PYTHONPATH`; it is not added to the bench build
image. The post-migration hook installs the app and creates or updates the
fields, then backfills existing CRM records. Disabling the option uninstalls
the app and removes its system-generated fields during a writable migration.
Read-only mode skips migrations, so enable or disable the feature in writable
mode first.

Server Scripts were considered as a way to avoid installing the app. Frappe
v16 requires `server_script_enabled` in `common_site_config.json` to run them,
which is a bench-wide setting rather than an isolated feature option. The
feature keeps its app-based hooks instead of enabling Server Scripts globally.

**Permissions:** note synchronization queries FCRM Notes with
`frappe.get_all`, which bypasses Frappe's user and record permissions. The
copied value is visible to anyone who can read the corresponding CRM record.
Review this behavior if FCRM Note visibility is more restrictive than access to
CRM Leads or Deals.
