#!/usr/bin/env python3
"""Regenerate the registry-derived sections of docs/shortcuts.md.

The global-shortcuts table and the non-global command inventory come
from the live command registry (App/CommandCenter.swift), stable action
IDs (Sources/OCCore/ActionID.swift), and English titles
(App/OCAppStrings.swift + App/Localizable.xcstrings). Notes carry
forward from the existing doc, keyed by action ID, so hand-written
descriptions survive regeneration; new actions print a reminder to
document them. Only the text between the shortcuts:begin/end sentinels
is rewritten; the local-shortcuts table and conflict policy stay
hand-maintained.

Usage: python3 Tools/generate-shortcuts.py [--check]
--check exits nonzero when the doc differs from generated output.
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOC = ROOT / "docs/shortcuts.md"
BEGIN = "<!-- shortcuts:begin -->"
END = "<!-- shortcuts:end -->"

ENTRY = re.compile(
    r"CommandMetadata\(\s*"
    r"action: \.(\w+),\s*title: ([^,\n]+),"
    r"(.*?)"
    r"globallyEligible: (true|false),\s*defaultBinding: ([^,]+?),\s*available: (true|false)\)",
    re.DOTALL,
)
ACTION_ID = re.compile(r"public static let (\w+) = ActionID\(\"([^\"]+)\"\)")
ACCESSOR_KEY = re.compile(r"static var (\w+).*?(?:text\(|forKey: )\"([^\"]+)\"")
REASON = re.compile(r"disabledReason: (nil|\"[^\"]*\")")


def action_ids():
    return dict(ACTION_ID.findall((ROOT / "Sources/OCCore/ActionID.swift").read_text()))


def accessor_titles():
    source = (ROOT / "App/OCAppStrings.swift").read_text()
    catalog = json.loads((ROOT / "App/Localizable.xcstrings").read_text())
    strings = catalog["strings"]
    titles = {}
    for accessor, key in ACCESSOR_KEY.findall(source):
        try:
            titles[accessor] = strings[key]["localizations"]["en"]["stringUnit"]["value"]
        except KeyError:
            titles[accessor] = f"??{key}??"
    return titles


def registry():
    source = (ROOT / "App/CommandCenter.swift").read_text()
    ids = action_ids()
    titles = accessor_titles()
    entries = []
    for name, title_expr, middle, eligible, binding, available in ENTRY.findall(source):
        title_expr = title_expr.strip()
        if title_expr.startswith("OCAppStrings."):
            title = titles.get(title_expr.split(".", 1)[1], title_expr)
        elif title_expr.startswith('"'):
            title = title_expr.strip('"')
        else:
            title = title_expr
        reason = REASON.search(middle)
        entries.append({
            "name": name,
            "id": ids.get(name, f"??{name}??"),
            "title": title,
            "eligible": eligible == "true",
            "binding": "unbound" if binding.strip() == "nil" else binding.strip(),
            "available": available == "true",
            "disabled": None if not reason or reason.group(1) == "nil" else reason.group(1).strip('"'),
        })
    return entries


def carried_notes():
    notes = {}
    in_table = False
    for line in DOC.read_text().splitlines():
        if line.startswith("## Global shortcuts"):
            in_table = True
            continue
        if in_table and line.startswith("## "):
            break
        if in_table and line.startswith("|") and "`" in line:
            cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
            if len(cells) >= 3 and cells[0].lower() != "action":
                found = re.search(r"`([^`]+)`", cells[0])
                if found:
                    notes[found.group(1)] = cells[2]
    return notes


def render(entries, notes):
    revision = subprocess.run(
        ["git", "rev-parse", "--short", "HEAD"], capture_output=True, text=True, cwd=ROOT
    ).stdout.strip()
    lines = [
        BEGIN,
        f"> Generated from the live command registry at {revision or 'unknown'} — do not",
        "> hand-edit this region. Run `python3 Tools/generate-shortcuts.py` after",
        "> registry changes; notes carry forward keyed by action ID.",
        "",
        "## Global shortcuts",
        "",
        "Global shortcuts work from any app; every one must include ⌘ or ⌃",
        "(product policy, enforced by the recorder). Unbound is a valid default.",
        "",
        "| Action | Default | Notes |",
        "|---|---|---|",
    ]
    need_notes = []
    for entry in entries:
        if not entry["eligible"]:
            continue
        note = notes.get(entry["id"], "")
        if not note:
            need_notes.append(entry["id"])
            note = "—"
        status = "" if entry["available"] else " (currently unavailable)"
        lines.append(f"| {entry['title']} (`{entry['id']}`){status} | {entry['binding']} | {note} |")
    lines += [
        "",
        "## Non-global commands",
        "",
        "Registry commands without a global binding. They live in menus,",
        "panels, or contextual shortcuts; availability matches the registry.",
        "",
        "| Action | Availability |",
        "|---|---|",
    ]
    for entry in entries:
        if entry["eligible"]:
            continue
        if entry["available"] and not entry["disabled"]:
            availability = "Available"
        elif entry["disabled"]:
            availability = f"Disabled: {entry['disabled']}"
        else:
            availability = "Future (shown disabled)"
        lines.append(f"| {entry['title']} (`{entry['id']}`) | {availability} |")
    lines.append(END)
    return "\n".join(lines) + "\n", need_notes


def main():
    check = "--check" in sys.argv
    entries = registry()
    generated, need_notes = render(entries, carried_notes())
    current = DOC.read_text()
    if BEGIN not in current or END not in current:
        print(f"{DOC} lacks shortcuts sentinels; refusing to rewrite")
        return 2
    head, rest = current.split(BEGIN, 1)
    _, tail = rest.split(END, 1)
    # Normalized joins: exactly one blank line around the region, so
    # regeneration is idempotent no matter the prior spacing.
    updated = head.rstrip("\n") + "\n\n" + generated.strip("\n") + "\n\n" + tail.strip("\n") + "\n"
    if check:
        if updated != current:
            print("docs/shortcuts.md is stale; run python3 Tools/generate-shortcuts.py")
            return 1
        print("shortcuts: in sync")
        return 0
    DOC.write_text(updated)
    print(f"shortcuts: regenerated {sum(1 for e in entries if e['eligible'])} global + "
          f"{sum(1 for e in entries if not e['eligible'])} non-global commands")
    for action_id in need_notes:
        print(f"shortcuts: {action_id} needs a Notes description in docs/shortcuts.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
