#!/bin/bash
# List code-signing identities available to this user (read-only).
set -euo pipefail
security find-identity -v -p codesigning
