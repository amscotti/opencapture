#!/usr/bin/env python3
"""Localization audit: pseudo-locale expansion report, format-specifier
validation, and an RTL structural scan.

Automated proxies for the release localization pass. The GUI halves
(pseudo-locale visual run, RTL mirroring run, -NSShowNonLocalizedStrings)
need a logged-in session and are run manually before a release.

Exit 0: catalogs well-formed, every % opens a valid specifier.
Exit 1: a malformed specifier (a String(format:) crash) or unreadable catalog.
RTL findings are reported, never failing: each needs human judgment.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [
    "App/Localizable.xcstrings",
    "Sources/OCDesign/Resources/Localizable.xcstrings",
    "Sources/OCUIOverlay/Resources/Localizable.xcstrings",
    "Sources/OCUISettings/Resources/Localizable.xcstrings",
    "Sources/OCUIEditor/Resources/Localizable.xcstrings",
    "Sources/OCUIHistory/Resources/Localizable.xcstrings",
    "Sources/OCUIRecording/Resources/Localizable.xcstrings",
    "Sources/OCUIStudio/Resources/Localizable.xcstrings",
]

ACCENTS = str.maketrans(
    "aegiosuyAEBCDEGHKNOPTUVXY",
    "àéĝîøšûýÀÉßÇÐÉĜĤĶÑØÞŢÚVẊÝ",
)

# printf specifiers String(format:) accepts: flags/width/precision/length
# then the conversion. %% is an escaped literal percent.
SPECIFIER = re.compile(r"%(?:\d+\$)?[-+0 #]*\d*(?:\.\d+)?[hlLz]*([%@a-zA-Z])")


def english_value(entry):
    try:
        return entry["localizations"]["en"]["stringUnit"]["value"]
    except KeyError:
        return None


def malformed_specifiers(value):
    """Literal % runs that open no valid specifier."""
    bad = []
    i = 0
    while i < len(value):
        if value[i] != "%":
            i += 1
            continue
        match = SPECIFIER.match(value, i)
        if match and match.group(1) in "%@dDuUxXoOfeEgGcCsSpaA":
            i = match.end()
        else:
            bad.append(value[i : i + 8])
            i += 1
    return bad


def pseudo(value):
    """Accented, ~40% longer pseudo-locale rendering."""
    core = value.translate(ACCENTS)
    pad = " ⁅" + "~" * max(4, int(len(value) * 0.4)) + "⁆"
    return "⁅" + core + pad


def main():
    failures = []
    longest = []
    total = 0
    for rel in CATALOGS:
        path = ROOT / rel
        try:
            catalog = json.loads(path.read_text())
        except (OSError, json.JSONDecodeError) as error:
            failures.append(f"{rel}: unreadable ({error})")
            continue
        for key, entry in catalog.get("strings", {}).items():
            value = english_value(entry)
            if value is None:
                failures.append(f"{rel}: {key} has no en stringUnit")
                continue
            total += 1
            for bad in malformed_specifiers(value):
                failures.append(f"{rel}: {key} has malformed specifier near {bad!r}")
            longest.append((len(pseudo(value)), rel, key, pseudo(value)))
    longest.sort(reverse=True)

    print(f"catalogs: {len(CATALOGS)}, en values: {total}")
    print(f"malformed format specifiers: {len([f for f in failures if 'specifier' in f])}")
    print()
    print("longest pseudo-locale renderings (truncation/layout review):")
    for width, rel, key, rendered in longest[:25]:
        parts = rel.split("/")
        short = parts[1] if parts[0] == "Sources" else parts[0]
        print(f"  [{width:3d}] {short}: {key} = {rendered[:90]}")
    print()
    print("RTL structural scan (SwiftUI leading/trailing is correct; absolute")
    print("left/right edges need a mirroring review):")
    risks = 0
    patterns = [
        "alignment: .left", "alignment: .right", "alignment:.left", "alignment:.right",
        "Edge.left", "Edge.right", ".topLeading", ".topTrailing", ".bottomLeading",
        ".bottomTrailing",
    ]
    for path in sorted((ROOT / "Sources").rglob("*.swift")):
        if ".build" in path.parts:
            continue
        try:
            text = path.read_text()
        except OSError:
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("//"):
                continue
            for pattern in patterns:
                if pattern in line and (pattern.startswith("Edge") or "alignment" in pattern):
                    print(f"  RISK {path.relative_to(ROOT)}:{lineno}: {stripped[:100]}")
                    risks += 1
    print(f"  absolute-edge findings: {risks}")
    if failures:
        print()
        print("FAILURES:")
        for failure in failures:
            print(f"  {failure}")
        return 1
    print()
    print("localization-audit: clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())
