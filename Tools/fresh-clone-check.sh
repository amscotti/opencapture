#!/bin/bash
# fresh-clone-check: clone this repo to a temp dir, then install, bootstrap,
# and verify from scratch. Usage: Tools/fresh-clone-check.sh [source-repo]
# Defaults to the current checkout (a local path clone exercises the same
# clean-tree path without needing a network remote).
set -euo pipefail

SOURCE="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
WORK="$(mktemp -d -t opencapture-fresh-XXXX)"
echo "fresh-clone-check: cloning $SOURCE -> $WORK/clone"

cleanup() {
  echo "fresh-clone-check: removing $WORK"
  rm -rf "$WORK"
}
trap cleanup EXIT

git clone "$SOURCE" "$WORK/clone"
cd "$WORK/clone"
mise install
mise run bootstrap
mise run verify
echo "fresh-clone-check: PASSED"
