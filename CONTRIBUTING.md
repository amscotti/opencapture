# Contributing to OpenCapture

## Setup

1. Install Xcode (minimum version in [Tools/expected-versions.env](Tools/expected-versions.env); CI runs `Tools/doctor.sh --strict` against that exact pin) and [mise](https://mise.jdx.dev).
2. `mise install && mise run bootstrap`
3. `mise run verify` — everything must be green before you start.
4. `mise run run` — launches the app from a local Debug build.

Tool versions live in `mise.toml` and `Tools/expected-versions.env`; never commit duplicate version lists elsewhere. If you do not use `mise`, install the same tool versions via Homebrew (`brew install xcodegen swiftlint xcbeautify`), run `xcodegen generate`, and build via `Tools/build-app.sh` or `xcodebuild`. See [docs/guide/install.md](docs/guide/install.md#without-mise-homebrew--direct-tools).

## How work lands

- Work in small, reviewable vertical slices on short-lived branches; changes land through reviewed PRs.
- One slice = one engine capability plus its minimal UI/integration. Define acceptance fixtures before coding: typed error paths, cancellation, settings migration, data ownership.
- Commits use Conventional Commits with stable feature IDs, e.g. `feat(CAP-04): add overlap-based stitching`. User-visible changes update the Unreleased section of [CHANGELOG.md](CHANGELOG.md).
- Fill in the PR template completely: feature IDs, gates run, literal evidence, design checklist for UI, docs updated.

## Gates (all required, none suppressible)

```sh
mise run verify   # doctor + lint + T1/T2/T3 + unsigned build
```

- `mise run format` must be idempotent (second run: no diff).
- New modules go in `docs/architecture/imports.json` before their first import; `mise run test-architecture` enforces the graph.
- Renderer changes need deterministic golden fixtures (`Tests/GoldenTests/`); record with `OC_RECORD_GOLDENS=1`, never auto-accept CI diffs.
- A failure blocked by hardware, permissions, or an undecided entry decision is reported `blocked` with evidence — not skipped, not faked.

## Code rules

- Swift 6 mode, strict concurrency, macOS 14 deployment target, warnings-as-errors. No `!` force unwraps/casts anywhere, including tests (use `#require`).
- No milestone references in code, comments, or tests. No networking APIs in shipping code (`Sources/`, `App/`).
- UI consumes `OCDesign` tokens; user content and geometry use domain models. All user-facing text goes in String Catalogs from day one.
- Public APIs are narrow (protocols + models + facade) with doc comments; everything else stays `internal`.

## Development signing and permissions

Local Debug bundles are ad-hoc signed, which is enough to build and run. Screen Recording / Microphone / Camera grants are tested through `open` of the built bundle; see `Tools/dev-signing/` for the tested TCC workflow. Never read or write TCC databases directly; use the documented `tccutil reset` helpers.

## Issues and release flow

- Bug reports need: macOS version, app version, steps, expected vs actual, and the error's Copy-details output (redacted). No real captures with other people's data — reproduce with synthetic content.
- Feature requests argue from a local-only workflow; anything needing accounts, uploads, or network calls is out of scope by design.
- Good first issues live in [docs/community/good-first-issues.md](docs/community/good-first-issues.md); post-1.0 candidates in [docs/community/roadmap.md](docs/community/roadmap.md).
- Releases cut from an accepted gate only: the release candidate freezes, the owner signs off after a week of daily use, and only then is a tag + artifact published. Never tag or publish from a branch.

## Conduct and security

Behave per [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Privacy boundaries and vulnerability reporting are in [SECURITY.md](SECURITY.md).
