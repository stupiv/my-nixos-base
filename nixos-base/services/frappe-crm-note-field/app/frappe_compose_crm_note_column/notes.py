import os

import frappe
from frappe.core.utils import html_to_plain_text

RECORD_DOCTYPES = ("CRM Lead", "CRM Deal")
FIELDNAME = os.environ.get("CRM_NOTE_COLUMN_FIELDNAME", "custom_latest_notes")


def note_text(content):
    return html_to_plain_text(content or "")


def latest_note(reference_doctype, reference_docname):
    for note in frappe.get_all(
        "FCRM Note",
        filters={"reference_doctype": reference_doctype, "reference_docname": reference_docname},
        fields=["content"],
        order_by="creation desc, modified desc, name desc",
        limit_page_length=1,
    ):
        return note_text(note.content)
    return ""


def sync_record(reference_doctype, reference_docname):
    if reference_doctype not in RECORD_DOCTYPES or not reference_docname:
        return
    if not frappe.db.exists(reference_doctype, reference_docname):
        return
    frappe.db.set_value(
        reference_doctype,
        reference_docname,
        FIELDNAME,
        latest_note(reference_doctype, reference_docname),
        update_modified=False,
    )


def on_save(doc, method=None):
    previous = doc.get_doc_before_save()
    if previous:
        previous_doctype = previous.get("reference_doctype")
        previous_docname = previous.get("reference_docname")
        if (
            previous_doctype != doc.get("reference_doctype")
            or previous_docname != doc.get("reference_docname")
        ):
            sync_record(previous_doctype, previous_docname)
    sync_record(doc.get("reference_doctype"), doc.get("reference_docname"))


def on_delete(doc, method=None):
    sync_record(doc.get("reference_doctype"), doc.get("reference_docname"))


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
            latest_notes[key] = note_text(note.content)

    for doctype in RECORD_DOCTYPES:
        for name in frappe.get_all(doctype, pluck="name"):
            frappe.db.set_value(
                doctype,
                name,
                FIELDNAME,
                latest_notes.get((doctype, name), ""),
                update_modified=False,
            )
