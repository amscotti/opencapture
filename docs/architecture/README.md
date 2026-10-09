# Module import allowlist

[imports.json](imports.json) is the machine-readable record of every instantiated target's exact project and framework imports (initial spec: plan §5.3). `mise run test-architecture` fails on unknown imports, missing target entries, cycles, unlisted target dependencies, or any drift between this manifest and the sources.

Adding a target: add its manifest entry first, then write code. Removing the last use of an import: update the manifest in the same commit.
