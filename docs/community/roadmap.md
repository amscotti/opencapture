# Roadmap seeds (post-1.0 candidates)

Owner decision queue, not commitments. Each needs its own scope
decision, plan amendment, and ADR before work starts. Source:
plan Appendix C, restated as trackable seeds.

## Automation

- **Shortcuts.app actions + richer URL scheme.** Native actions
  on top of the `opencapture://` vocabulary (WF-09).
- **CLI companion** for capture automation over the same
  dispatcher (no new privileged surface).
- **AppleScript/JXA surface** on top of the URL scheme.

## Capture and export

- **History search**: full-text over titles/apps and local OCR
  text of screenshots.
- **Additional export formats**: TIFF/PDF export, WebM research
  (each needs a codec/format ADR like ADR-0014).
- **Image compression refinements** beyond the v1 quality
  controls (IO-01 stays the contract).
- **Native HDR export** and a portable single-file project /
  archive format (separate codec/container decisions).

## Product surface

- **Community localizations** beyond English (infrastructure
  ships in v1; see `docs/guide/translating.md`).
- **More OCR language coverage notes** as Vision revisions land.
- **Presentation mode** (auto-layout for screen-share
  scenarios); combined recordings.
- **UI theming**: accent choices as an accessibility/identity
  feature (light/dark ship in v1).

## Distribution and platform

- **Developer ID signing + notarization** (separate ADR; v1 is
  ad-hoc-signed and unnotarized by decision).
- **Share-menu extension** (sandboxed target + signing/handoff
  design; v1 ships in-process Services only).
- **Homebrew cask** (separate distribution ADR).
- **Additional architecture support / performance work** guided
  by field reports (Intel scope stays a D-03 decision).

## Extensibility (research)

- **Plugin/extension API research**, constrained to remain
  network-free and permission-honest.
