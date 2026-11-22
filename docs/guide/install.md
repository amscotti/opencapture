# Install

## Requirements

- macOS 14 (Sonoma) or later.
- Apple silicon (arm64). This release is Apple-silicon-only;
  Intel Macs are not supported in v1.
- About 100 MB free for the app plus room for your captures.

## Option A: build from source (recommended)

Building from source is the primary distribution. You need Xcode
(minimum version in `Tools/expected-versions.env`; CI pins the exact
build listed there) and [mise](https://mise.jdx.dev):

```sh
git clone https://github.com/amscotti/opencapture.git opencapture
cd opencapture
mise trust   # if mise prompts for a newly cloned config
mise install
mise run run
```

`Tools/doctor.sh` checks your host architecture (`arm64`), full
Xcode selection, minimum Xcode/Swift versions, and required tools
(warning on newer Xcode patches locally; pass `--strict` for exact
CI parity). `mise run run` builds the Debug bundle with local ad-hoc
signing and launches it. The camera-viewfinder icon appears in your
menu bar.

For a release-mode bundle instead:

```sh
mise run release-build
```

which prints the `.app`, `manifest.json`, and `.zip` paths and writes
a basename-relative `OpenCapture-<version>.zip.sha256` alongside the
archive. Verify a downloaded archive and checksum file from the same
directory with:

```sh
shasum -a 256 -c OpenCapture-*.zip.sha256
```

### Without mise (Homebrew / direct tools)

If you prefer Homebrew instead of `mise`:

```sh
brew install xcodegen swiftlint xcbeautify
xcodegen generate
Tools/build-app.sh
open "$(cat build/app-path.txt)"
```

You can also open the generated `OpenCapture.xcodeproj` in Xcode
after running `xcodegen generate` (never commit `.xcodeproj`).

## Option B: release-candidate ZIP

The 0.9.0 release candidate ships as an ad-hoc-signed,
**unnotarized** ZIP. Developer ID signing and notarization are
deferred past v1, so macOS treats the first launch like any app
from an unidentified developer. This is expected, not a defect:

1. Unzip the archive, open the extracted `OpenCapture-0.9.0` folder,
   and drag `OpenCapture.app` to Applications (or run it in place).
2. Double-click it. macOS refuses to open it and says the app
   cannot be verified.
3. Open System Settings → Privacy & Security, scroll to the
   Security section, and click **Open Anyway**, then **Open** in
   the confirmation dialog.
4. The menu-bar icon appears. Later launches open normally.

These steps were verified on macOS 26; the Privacy & Security
location is the same on macOS 14 and 15, where the button also
reads Open Anyway. If your Mac is managed by an organization,
these controls may be disabled — ask your administrator.

> Never bypass Gatekeeper with `xattr -d com.apple.quarantine`
> or by disabling system security. The Open Anyway flow above
> keeps every other protection on.

## First launch

The welcome window explains the three promises (fast, local,
free) and walks through permissions — see
[Permissions](permissions.md). You can continue without granting
anything: file import, editing, and export always work, and each
capture path asks again when you first use it.

## Updating

There is no auto-update. To update, build or download the newer
release and replace the app. Because builds are ad-hoc signed, you
may need to remove the older OpenCapture entry in System Settings →
Privacy & Security → Screen Recording and re-approve after updating
(see [Permissions](permissions.md)). Your settings, history, pins,
and projects live in `~/Library/Application Support/OpenCapture/`
and UserDefaults, and survive replacement. A rename of the app
bundle never touches that data.
