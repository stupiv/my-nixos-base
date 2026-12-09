# CRM note-column Frappe app

`hooks.py` registers FCRM Note update and delete events. `notes.py` converts note content to plain text and synchronizes the newest note to CRM Lead and CRM Deal. `install.py` creates or updates the system-generated fields, backfills existing records, and removes managed fields when the feature app is uninstalled.

The active fieldname comes from `CRM_NOTE_COLUMN_FIELDNAME`, configured by `myOpt.frappe-v16-compose.<instance>.crm-note-column-fieldname`. The containing feature README documents the migration lifecycle and permissions.
