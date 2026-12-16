import json
import os
import sys

import frappe
from frappe.core.utils import html_to_plain_text
from frappe.custom.doctype.custom_field.custom_field import create_custom_fields

RECORD_DOCTYPES = ("CRM Lead", "CRM Deal")
DEFAULT_FIELDNAME = "custom_latest_notes"
FIELDNAME = os.environ.get("CRM_NOTE_FIELD_NAME", DEFAULT_FIELDNAME)
FIELD_LABEL = os.environ.get("CRM_NOTE_FIELD_LABEL", "").strip()
FIELD_DESCRIPTION = "Automatically synchronized with the most recent CRM note."
MANAGED_MARKER = "CRM_NOTE_COLUMN_MANAGED = True"
SERVER_SCRIPT_NAMES = (
    "CRM Note Column - After Save",
    "CRM Note Column - After Delete",
)


def managed_fields(doctype):
    return frappe.get_all(
        "Custom Field",
        filters={"dt": doctype, "is_system_generated": 1},
        fields=["name", "fieldname", "description"],
    )


def backfill():
    latest_notes = {}
    for note in frappe.get_all(
        "FCRM Note",
        filters={"reference_doctype": ("in", RECORD_DOCTYPES)},
        fields=["reference_doctype", "reference_docname", "content"],
        order_by="creation desc, modified desc, name desc",
    ):
        key = (note.reference_doctype, note.reference_docname)
        if key not in latest_notes:
            latest_notes[key] = html_to_plain_text(note.content or "")

    for doctype in RECORD_DOCTYPES:
        for name in frappe.get_all(doctype, pluck="name"):
            frappe.db.set_value(
                doctype,
                name,
                FIELDNAME,
                latest_notes.get((doctype, name), ""),
                update_modified=False,
            )


def event_script(event):
    fieldname = json.dumps(FIELDNAME)
    sync_function = f"""
def sync_record(reference_doctype, reference_docname):
    if reference_doctype not in ("CRM Lead", "CRM Deal") or not reference_docname:
        return
    if not frappe.db.exists(reference_doctype, reference_docname):
        return
    notes = frappe.get_all(
        "FCRM Note",
        filters={{
            "reference_doctype": reference_doctype,
            "reference_docname": reference_docname,
        }},
        fields=["content"],
        order_by="creation desc, modified desc, name desc",
        limit_page_length=1,
    )
    value = html2text(notes[0].get("content") or "") if notes else ""
    frappe.db.set_value(
        reference_doctype,
        reference_docname,
        FIELDNAME,
        value,
        update_modified=False,
    )
"""
    if event == "After Save":
        body = """
previous = doc.get_doc_before_save()
if previous:
    old_doctype = previous.get("reference_doctype")
    old_docname = previous.get("reference_docname")
    if (
        old_doctype != doc.get("reference_doctype")
        or old_docname != doc.get("reference_docname")
    ):
        sync_record(old_doctype, old_docname)
sync_record(doc.get("reference_doctype"), doc.get("reference_docname"))
"""
    else:
        body = """
sync_record(doc.get("reference_doctype"), doc.get("reference_docname"))
"""
    return (
        f"{MANAGED_MARKER}\n"
        f"FIELDNAME = {fieldname}\n"
        f"{sync_function}\n"
        f"{body.lstrip()}"
    )


def set_server_script(name, event):
    values = {
        "script_type": "DocType Event",
        "reference_doctype": "FCRM Note",
        "doctype_event": event,
        "disabled": 0,
        "script": event_script(event),
    }
    if frappe.db.exists("Server Script", name):
        doc = frappe.get_doc("Server Script", name)
        if MANAGED_MARKER not in (doc.script or ""):
            raise RuntimeError(f"Server Script {name} already exists and is not managed by this feature.")
        doc.update(values)
        doc.save(ignore_permissions=True)
    else:
        doc = frappe.get_doc({"doctype": "Server Script", "name": name, **values})
        doc.insert(ignore_permissions=True)


def remove_server_scripts():
    for name in SERVER_SCRIPT_NAMES:
        if not frappe.db.exists("Server Script", name):
            continue
        doc = frappe.get_doc("Server Script", name)
        if MANAGED_MARKER not in (doc.script or ""):
            raise RuntimeError(f"Server Script {name} exists and is not managed by this feature.")
        frappe.delete_doc("Server Script", name, ignore_permissions=True, force=True)


def install():
    if not FIELD_LABEL:
        raise RuntimeError("CRM_NOTE_FIELD_LABEL must be explicitly configured.")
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
                    "label": FIELD_LABEL,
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

    set_server_script(SERVER_SCRIPT_NAMES[0], "After Save")
    set_server_script(SERVER_SCRIPT_NAMES[1], "After Delete")


def uninstall():
    frappe.set_user("Administrator")
    remove_server_scripts()
    for doctype in RECORD_DOCTYPES:
        for field in managed_fields(doctype):
            is_legacy_field = field.fieldname == DEFAULT_FIELDNAME
            is_managed_field = field.description == FIELD_DESCRIPTION
            if field.fieldname == FIELDNAME or is_legacy_field or is_managed_field:
                frappe.delete_doc("Custom Field", field.name, ignore_permissions=True, force=True)


def manage():
    if os.environ.get("CRM_NOTE_FIELD_ENABLED") == "1":
        install()
    else:
        uninstall()


def main():
    os.chdir("sites")
    frappe.init(sys.argv[1])
    try:
        frappe.connect()
        manage()
        if frappe.db:
            frappe.db.commit()
    finally:
        frappe.destroy()


if __name__ == "__main__":
    main()
