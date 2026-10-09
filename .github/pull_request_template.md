# Pull request

## Feature IDs and parts
<!-- Stable feature IDs, e.g. CAP-01 (area drag + readout).
Infrastructure PRs: write "none" and name the modules touched. -->

## Scope
<!-- Observable behavior delivered by this slice. -->

## Gates run
<!-- Exact commands + results. `mise run verify` is required; add targeted
filters/QA scripts for the touched area. Paste failures too, with the fix. -->
- [ ] `mise run verify` — green (paste tail or link run)
- [ ] Targeted checks: <!-- e.g. swift test --filter ... -->

## Literal evidence
<!-- Command output, screenshots, or gate-record paths. Verbal claims do not close gates. -->

## Design checklist (UI-touching PRs only)
- [ ] Uses `OCDesign` tokens/components for UI chrome
- [ ] Verified in light and dark (screenshots attached)
- [ ] Full keyboard path exists; shortcuts shown in tooltip and menu
- [ ] VoiceOver labels + focus order tested
- [ ] Reduce Motion / Reduce Transparency honored
- [ ] Strings in String Catalog; no hardcoded user-facing text
- [ ] Empty / error / disabled / progress states exist where applicable

## Docs updated
<!-- User guide, shortcuts, architecture, CHANGELOG (Unreleased). -->
- [ ] Docs updated (list files) or not needed (why)
