# Translating OpenCapture

v1 ships English only. The infrastructure is ready for community
languages: every user-facing string lives in a String Catalog
(`Localizable.xcstrings`), one per UI module plus the app shell,
and the architecture suite fails the build on hardcoded UI text
or dead keys.

## How to contribute a language

1. Open the project in Xcode 26.5 (`mise run generate`, then
   open `OpenCapture.xcodeproj`).
2. For each catalog below, add your language in the File
   inspector and translate every key. Do not translate the
   keys themselves — only the values.
3. Build and run in your language (System Settings → General →
   Language & Region, or launch with `-AppleLanguages '(de)'`).
4. Check the [pseudo-locale guidance](#pseudo-locale-and-rtl):
   truncation, mirrored layout, and plural/format correctness.
5. Open a PR with the catalogs plus a screenshot of Settings
   and one editor surface in your language.

Catalogs (8):

- `App/Localizable.xcstrings` — menus, alerts, recording flows
- `Sources/OCDesign/Resources/Localizable.xcstrings` — shared
  buttons, error titles/messages, toasts
- `Sources/OCUIOverlay/Resources/Localizable.xcstrings` —
  selection overlay, Quick Access cards, pins, scrolling, timer
- `Sources/OCUISettings/Resources/Localizable.xcstrings` —
  Settings panes and onboarding
- `Sources/OCUIEditor/Resources/Localizable.xcstrings` — editor
  and backgrounds
- `Sources/OCUIHistory/Resources/Localizable.xcstrings` —
  history browser
- `Sources/OCUIRecording/Resources/Localizable.xcstrings` —
  recording setup, HUD, trim
- `Sources/OCUIStudio/Resources/Localizable.xcstrings` — Studio

## Rules

- **Keep every format specifier** (`%@`, `%d`, `%0.2f`) exactly
  once per value, in an order your language needs — positional
  specifiers (`%1$@`) are allowed. A stray `%` crashes
  `String(format:)`; `Tools/localization-audit.py` rejects one.
- **Key-cap and shortcut names stay symbolic**: single letters
  (`C`), arrows (`←`), and modifiers (`⌘`) do not translate.
  The word for the Space key (`studio.transport.shortcutSpace`)
  does.
- **Do not translate** design IDs, action IDs, error codes,
  file extensions, or the `opencapture://` vocabulary.
- **Error copy** (`error.*` titles/messages) follows "what
  happened + what to do next". Keep titles short enough for an
  alert header.
- **Services menu titles** (`Annotate with OpenCapture`, …)
  live in `project.yml`'s `NSServices` block, not in a catalog;
  flag them in your PR so a maintainer wires
  `InfoPlist.strings` for them.

## Pseudo-locale and RTL

Before submitting, run the automated proxies:

```sh
python3 Tools/localization-audit.py
```

which validates every format specifier, reports the longest
pseudo-locale renderings for truncation review, and scans for
absolute left/right layout (the codebase uses
leading/trailing throughout, so a clean report is expected).
Then run the app once with
`-NSForceRightToLeftWritingDirection YES` and once with
`-NSShowNonLocalizedStrings YES`, and attach both screenshots
to the PR. Interpolated sentences (`label: value`) keep English
word order in v1 — note any that read wrong in your language
and a maintainer will convert them to positional formats.
