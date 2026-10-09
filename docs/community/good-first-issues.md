# Good first issues (seed)

Filed as real issues once the repository is published; until
then this list seeds the tracker. Each is scoped to one or two
sittings, has a clear done-state, and needs no permissioned
hardware.

1. **Translate the app into your language.** Follow
   `docs/guide/translating.md`: eight catalogs, pseudo-locale
   run, RTL screenshots. Done when the PR builds green and the
   reviewer walks Settings + one editor surface in the new
   language.
2. **Add a capture sound pack.** Sounds are data + a Settings
   picker today (`WF-07`). Design two original sounds (capture,
   countdown tick) with provenance, wire the picker, and add
   the mute-path test. Done when both play, mute holds, and no
   sound spams on rapid captures.
3. **Background design pair.** Add two original procedural
   designs to `BackgroundDesign.allDesigns` (spec + names +
   catalog keys + contrast/grid acceptance). Done when the
   golden suite covers them and the settings/editor pickers
   list them.
4. **Troubleshooting entry with a failing fixture.** Pick one
   untested `docs/guide/troubleshooting.md` claim and add the
   missing deterministic test (corrupt input, busy command,
   revoked permission fake). Done when the test fails without
   the handling and passes with it.
5. **Docs walkthrough fixes.** Follow `docs/guide/` on a clean
   account and file one PR per friction found (wrong menu name,
   missing step, stale screenshot). Done when every step works
   verbatim on the clean account.
6. **History footer accuracy.** The retention footer shows
   logical asset bytes; verify the APFS-clone caveat against
   real measurements on 1.0 data and tighten the copy. Done
   when the footer, the guide, and a storage-reporting test
   agree.
7. **Accessibility spot-check.** Run one surface with VoiceOver
   and keyboard only, file findings as issues with recordings,
   and fix what is mechanical (labels, order, hit targets). Done
   when the surface's checklist row is green with evidence.

Every issue follows the repo gates: `mise run verify` green,
no suppressed checks, evidence over claims. Mentors: point at
[CONTRIBUTING.md](../../CONTRIBUTING.md) and the owning module's
tests before answering.
