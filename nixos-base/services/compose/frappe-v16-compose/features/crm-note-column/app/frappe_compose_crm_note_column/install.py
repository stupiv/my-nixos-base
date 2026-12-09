import os

import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

from frappe_compose_crm_note_column.notes import backfill

RECORD_DOCTYPES = ("CRM Lead", "CRM Deal")
DEFAULT_FIELDNAME = "custom_latest_notes"
FIELDNAME = os.environ.get("CRM_NOTE_COLUMN_FIELDNAME", DEFAULT_FIELDNAME)
FIELD_DESCRIPTION = "Automatically synchronized with the most recent CRM note."


def managed_fields(doctype):
    return frappe.get_all(
        "Custom Field",
        filters={"dt": doctype, "is_system_generated": 1},
        fields=["name", "fieldname", "description"],
    )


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
                    "description": FIELD_DESCRIPTION,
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

    for doctype in RECORD_DOCTYPES:
        for field in managed_fields(doctype):
            is_legacy_field = field.fieldname == DEFAULT_FIELDNAME
            is_managed_field = field.description == FIELD_DESCRIPTION
            if field.fieldname != FIELDNAME and (is_legacy_field or is_managed_field):
                frappe.delete_doc("Custom Field", field.name, ignore_permissions=True, force=True)


def uninstall():
    frappe.set_user("Administrator")
    for doctype in RECORD_DOCTYPES:
        for field in managed_fields(doctype):
            is_legacy_field = field.fieldname == DEFAULT_FIELDNAME
            is_managed_field = field.description == FIELD_DESCRIPTION
            if field.fieldname == FIELDNAME or is_legacy_field or is_managed_field:
                frappe.delete_doc("Custom Field", field.name, ignore_permissions=True, force=True)
