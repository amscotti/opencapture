# Dev signing & TCC helpers

Read-only helpers plus print-first reset recipes. Resetting TCC revokes
the *user's own* grants — run resets only on a dedicated test account,
never on a working machine, and never without naming the exact service
and bundle.

## List available signing identities (read-only)

```sh
Tools/dev-signing/list-identities.sh
```

Expected on a host without certificates: `0 valid identities found`.
The app builds and runs ad-hoc signed; ad-hoc code signatures derive a
unique CDHash on each build, so TCC grants are not assumed to persist
across rebuilds.

## Create a development signing identity (recipe, needs Apple Developer membership)

1. Xcode → Settings → Accounts → add your Apple ID.
2. Manage Certificates → + → Apple Development. Xcode installs the
   certificate into your login keychain; `list-identities.sh` then
   shows `Apple Development: <name> (<TEAMID>)`.
3. Record the identity name in your local (uncommitted) notes — never in
   the repo — and pass it explicitly to any signed build. The repo's
   `CODE_SIGN_IDENTITY` stays ad-hoc (`-`) until a stable development
   signing identity workflow is adopted from measured evidence.

No self-signed CA recipe is given: self-signed certificates do not
improve TCC behavior over ad-hoc and only add trust-store risk.

## Reset TCC for OpenCapture (test account only)

Print the scoped commands without running them:

```sh
Tools/dev-signing/tcc-reset.sh
```

Execute one service reset (requires typing the service name back):

```sh
Tools/dev-signing/tcc-reset.sh --execute ScreenCapture com.opencapture.app
```

Valid services for this app: `ScreenCapture`, `Microphone`, `Camera`,
`Accessibility`, `ListenEvent`. There is no `tccutil list`: verify
state through the app's onboarding statuses and the real capture path,
not by reading TCC databases.

## Rebuild-persistence comparison

1. On the test account, grant Screen Recording to the Debug build.
2. Rebuild (`mise run build-app`), relaunch, re-check status.
3. Repeat with the named development identity from the recipe above.
4. Record granted/still-granted/re-prompted per identity in the gate
   folder. One observation per identity is a hint, not proof — repeat
   before claiming stability.
