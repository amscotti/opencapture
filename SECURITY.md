# Security and Privacy

## Privacy boundaries (accurate statement)

- OpenCapture and any bundled runtime helper must not initiate network communication, including localhost listeners. This is enforced by shipping-source checks, runtime-dependency review, offline acceptance runs, and a process-attributed network audit.
- Build-time dependency and tool downloads are allowed and are distinct from runtime behavior.
- The v1 app is non-sandboxed, so no kernel mechanism prohibits networking: the guarantee is process-level (our code paths), verified by the measures above — not by the absence of entitlements.
- User-requested system sharing, opening a destination app, or saving into an OS-synced folder may cause *other processes* to communicate. Those are outside OpenCapture's process-level promise and are described as such in user documentation.
- Captures, OCR results, camera/audio input, event journals, and projects may contain sensitive data. Logs carry identifiers and timings only — never captured payloads, recognized text, file contents, or keystrokes.

## What to expect from this repository

- No accounts, telemetry, analytics, crash-report uploads, or auto-update services — in the app or the repo tooling.
- Secrets (signing identities, tokens) are never committed. CI uses only the pinned public actions in `.github/workflows/`.

## Reporting a vulnerability

Do not open a public issue for a suspected vulnerability. Until the repository is published, report privately to the project owner with: affected revision, reproduction steps, and impact assessment — redacting any captured content. After publication, use GitHub's private security advisories. Expect acknowledgment within 7 days and a fix-or-mitigation plan before any public disclosure.
