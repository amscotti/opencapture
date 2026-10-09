#!/usr/bin/env python3
"""Generate Sources/OCUIHistory/Resources/Localizable.xcstrings from the copy table."""
import json
from pathlib import Path

COPY = {
    "history.title": "History",
    "history.filter": "Show",
    "history.filter.all": "All",
    "history.filter.screenshots": "Screenshots",
    "history.filter.scrolls": "Scrolling",
    "history.filter.imports": "Imports",
    "history.filter.projects": "Projects",
    "history.clear": "Clear History…",
    "history.clear.confirmTitle": "Clear history?",
    "history.clear.confirmMessage": "This deletes every history entry and its stored copy. Pinned screenshots, saved projects, and exported files are not affected.",
    "history.clear.confirmAction": "Clear History",
    "history.cancel": "Cancel",
    "history.empty.title": "No captures yet",
    "history.empty.message": "Captures appear here while history is enabled. Change retention in Settings → History.",
    "history.today": "Today",
    "history.yesterday": "Yesterday",
    "history.action.open": "Open",
    "history.action.annotate": "Annotate",
    "history.action.copy": "Copy",
    "history.action.pin": "Pin",
    "history.action.restore": "Restore",
    "history.action.reveal": "Reveal in Finder",
    "history.action.ocr": "Copy Text (OCR)",
    "history.action.rename": "Rename",
    "history.action.delete": "Delete",
    "history.footer.retention": "Keeping %@ · %@",
    "history.footer.off": "History is off",
    "history.footer.items": "%@ items",
    "history.retention.day": "1 day",
    "history.retention.week": "1 week",
    "history.retention.month": "1 month",
}

catalog = {"sourceLanguage": "en", "strings": {}, "version": "1.0"}
for key in sorted(COPY):
    catalog["strings"][key] = {
        "localizations": {"en": {"stringUnit": {"state": "translated", "value": COPY[key]}}}
    }

out = Path(__file__).resolve().parent.parent / "Sources/OCUIHistory/Resources/Localizable.xcstrings"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"wrote {len(COPY)} keys to {out}")
