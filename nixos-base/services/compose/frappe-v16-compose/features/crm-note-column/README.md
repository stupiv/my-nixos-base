# CRM note column

Enable this feature for a Frappe v16 Compose instance with
`myOpt.frappe-v16-compose.<instance>.features.crm-note-column = true;`.
The CRM app must also be enabled.

The feature installs a small Frappe app at runtime and adds read-only
`custom_latest_notes` Long Text fields to CRM Lead and CRM Deal. Each field
contains the complete plain-text content of the newest FCRM Note for that
record; the feature does not truncate it to a preview length. The CRM list UI
may visually truncate a long cell, while the full value remains in the field.

The app source is mounted read-only into the bench containers and added to
`PYTHONPATH`; it is not added to the bench build or its Nix store path. The
shared migration script exposes generic pre/post migration hooks, and this
feature owns the post-migration install, backfill, and uninstall logic here.
Disabling the option removes the feature app and its system-generated fields
during a writable migration. Read-only mode skips migrations, so enable or
disable the feature in writable mode first.

**Permissions:** note synchronization queries FCRM Notes with
`frappe.get_all`, which bypasses Frappe's user and record permissions. The
copied value is visible to anyone who can read the corresponding CRM record.
Review this behavior if FCRM Note visibility is more restrictive than access to
CRM Leads or Deals.
