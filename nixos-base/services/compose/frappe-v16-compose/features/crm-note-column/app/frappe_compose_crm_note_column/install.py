import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

from frappe_compose_crm_note_column.notes import backfill

RECORD_DOCTYPES = ("CRM Lead", "CRM Deal")
FIELDNAME = "custom_latest_notes"


def install():
    frappe.set_user("Administrator")
    for doctype in RECORD_DOCTYPES:
        field = frappe.db.get_value(
            "Custom Field",
            {"dt": doctype, "fieldname": FIELDNAME},
            ["name", "is_system_generated"],
            as_dict=True,
        )
        if field and not field.is_system_generated:
            raise RuntimeError(f"{doctype}.{FIELDNAME} is already owned by another custom field.")

    create_custom_fields(
        {
            doctype: [
                {
                    "fieldname": FIELDNAME,
                    "fieldtype": "Long Text",
                    "label": "Latest Notes",
                    "insert_after": "website",
                    "in_list_view": 1,
                    "read_only": 1,
                }
            ]
            for doctype in RECORD_DOCTYPES
        },
        update=True,
    )
    backfill()


def uninstall():
    frappe.set_user("Administrator")
    for doctype in RECORD_DOCTYPES:
        field = frappe.db.get_value(
            "Custom Field",
            {"dt": doctype, "fieldname": FIELDNAME},
            ["name", "is_system_generated"],
            as_dict=True,
        )
        if field and field.is_system_generated:
            frappe.delete_doc("Custom Field", field.name, ignore_permissions=True, force=True)
