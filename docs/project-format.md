# `.ocproj` project format (v1)

Editable annotation and Studio video projects. This spec is normative
for v1 writers; readers preserve unknown fields and refuse unsupported
newer major versions (see Failure taxonomy and Versioning policy below). Owner modules:
`OCAnnotation` (`ProjectStore`) for kind `annotation`, `OCStudio`
(`StudioStore`) for kind `studio`; the shared envelope and layout
limits live in `OCCore` (`ProjectEnvelope`, `ProjectPackageLayout`).

System registration: UTI `com.opencapture.project` (conforms to
`com.apple.package` + `public.composite-content`), extension
`ocproj`, `CFBundleTypeRole: Editor`, `LSHandlerRank: Owner`
(`project.yml` → `App/DocumentTypes.plist`).

## Retention warning

**Projects retain unredacted source data.** The package stores the
original base image plus every placed-image asset, even where
opaque-fill redaction covers them on canvas. Projects are working
files, not sharing artifacts: the Annotate pane labels this
(`prefs.annotate.projectRetention`), and default sharing always uses
flattened image exports. Never send a `.ocproj` to share a redacted
screenshot.

## Package layout

A directory package (Finder shows one file):

```text
Name.ocproj/
  manifest.json        # envelope (sorted keys, ≤8 MiB)
  assets/
    base.png           # original base image, PNG
    <name>.png         # one PNG per placed/combined image asset
    thumbnail.png      # derived ≤512px flattened preview (optional)
```

- Asset references are package-relative (`assets/base.png`).
  Absolute paths, `..` escapes, and symlinks are refused
  (`projectCorrupt`); at most 64 assets, each ≤512 MiB, validated
  before any media loads.
- `thumbnail.png` is a derived preview. Loaders must not treat it
  as an editable asset (`imageAssets` excludes it); writers may
  omit it.

## Envelope (`manifest.json`)

```json
{
  "formatVersion": 1,
  "minimumReaderVersion": 1,
  "kind": "annotation",
  "created": "2026-10-06T00:00:00Z",
  "appVersion": "0.1.0",
  "payload": { "...": "see below" },
  "unknownFields": { "...": "preserved verbatim" }
}
```

- Dates are ISO-8601; keys are sorted for deterministic saves.
- `kind` is `annotation` or `studio`. Foreign kinds refuse as
  `projectCorrupt` (reason `unsupported-kind`).
- `formatVersion > 1` refuses as `projectUnsupportedVersion`
  **without touching stored bytes** — never a silent rewrite, never
  a lossy open. `LoadedProject.canSave` gates saving; newer majors
  are not openable at all in v1 readers.
- Unknown top-level envelope keys round-trip through
  `unknownFields` byte-identically on compatible resaves.

## Annotation payload

```json
"payload": {
  "baseAsset": "assets/base.png",
  "objects": [
    { "id": "…", "type": "arrow", "params": { "start": …, "end": … } }
  ],
  "canvas": { "cropRect": …, "expandFill": … },
  "background": { "style": … },
  "nextCounterNumber": 4
}
```

- `objects` render in array order (z-order), except counters, which
  always render on top. Each object carries a stable UUID in `id`.
- Object `type` is one of `arrow`, `line`, `shape`, `pencil`,
  `highlighter`, `text`, `counter`, `spotlight`, `obscure`,
  `image`; `params` holds the typed payload. Unknown types decode
  to `.unknown` with raw params preserved, render skipped, and
  resave intact.
- `image` objects reference `assetName`; every referenced asset
  must exist or open fails loudly (`image-asset-missing`) — silent
  content loss is never acceptable.
- `canvas.cropRect` is the crop state; `expandFill` is the detected
  surrounding color for out-of-base regions. `background` is `.none`
  or a styled background (design/custom/plain + geometry).
- Unknown payload keys survive compatible resaves via
  `unknownFields`, same as the envelope.

## Studio package (`kind: studio`)

```text
Name.ocproj/
  manifest.json        # envelope (sorted keys, ≤8 MiB)
  sources/
    screen.mp4         # bundle screen track, or the flat import
    mic.m4a …          # bundle mic segments, when captured
    system.m4a         # bundle system track, when captured
    camera.mp4         # bundle camera track, when captured
    events.json        # bundle journal, when captured
    appearances/       # bundle cursor assets, when captured
  thumbnail.png        # optional poster (derived, never editable)
```

- Sources embed under `sources/` so the project is
  self-contained: moving, renaming, or re-exporting never
  depends on the original recording bundle or export location,
  and history/source pruning cannot break a saved project
  (`movedPackageReopensWithIdenticalDecisions`).
- Source references are package-relative. Absolute paths, `..`
  escapes, and symlinks are refused (`projectCorrupt`); each
  staged source is capped at 8 GiB
  (`StudioPackageLayout.maxSourceBytes`).
- The Studio payload carries the source description plus
  versioned decisions: trim segments, zoom keys, cursor, click
  style, key captions, camera, background, blur, and audio.
  Missing keys decode to defaults (tolerant decode); unknown
  keys round-trip preserved (`tolerantDecodeFillsDefaults`,
  `payloadRoundTripsWithUnknownKeysPreserved`).
- Open failures use the shared taxonomy below, plus
  `studioSourceMissing` when a referenced source file is gone
  and `studioUnsupportedVersion` for newer majors (bytes
  untouched, never a silent rewrite).

## Save protocol

1. Write the full package into a dot-prefixed staging sibling
   (`.<name>.staging-<uuid>`) on the destination volume.
2. Write `manifest.json` atomically (`.atomic`).
3. Commit with `replaceItemAt` over an existing package (or move
   into place for a new one); remove staging on any failure.
4. A failed save never leaves a half-written package at the
   destination; the prior package stays intact
   (`interruptedSaveLeavesPriorPackageIntact`).

## Failure taxonomy

| Condition | Error |
|---|---|
| Not a directory package | `projectCorrupt` (`not-a-package`) |
| Manifest missing/unreadable/invalid/oversize | `projectCorrupt` (`manifest-*`) |
| Payload undecodable | `projectCorrupt` (`payload-invalid`) |
| Base or image asset missing | `projectCorrupt` (`*-asset-missing`) |
| Foreign kind | `projectCorrupt` (`unsupported-kind`) |
| `formatVersion` newer than the reader | `projectUnsupportedVersion` (bytes untouched) |

Corrupt-input coverage: targeted fixtures plus a seeded 64-mutant
byte-mutation fuzz (`mutatedManifestsFailCleanlyNeverTrap`) — every
mutant opens or throws `OCError`, never traps, and failed opens
leave the manifest bytes alone.

## Versioning policy

- Minor additions ship as optional keys with reader defaults; they
  must not bump `formatVersion`.
- Breaking payload changes bump `formatVersion` and set
  `minimumReaderVersion` to the oldest reader that opens them
  losslessly.
- Writers always stamp the current version they fully implement;
  readers refuse (never downgrade) anything newer.
