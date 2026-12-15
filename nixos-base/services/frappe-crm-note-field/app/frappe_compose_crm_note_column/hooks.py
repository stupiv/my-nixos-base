app_name = "frappe_compose_crm_note_column"
app_title = "Frappe Compose CRM Note Column"
app_publisher = "Frappe Compose"
app_description = "Synchronize the latest Frappe CRM note to its lead or deal."
app_email = ""
app_license = "MIT"

before_uninstall = "frappe_compose_crm_note_column.install.uninstall"
doc_events = {
    "FCRM Note": {
        "on_update": "frappe_compose_crm_note_column.notes.on_save",
        "after_delete": "frappe_compose_crm_note_column.notes.on_delete",
    }
}
