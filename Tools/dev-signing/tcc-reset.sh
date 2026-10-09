#!/bin/bash
# Print (default) or execute (with --execute) scoped TCC resets for OpenCapture.
#
# Usage:
#   tcc-reset.sh                                   # print recipes only
#   tcc-reset.sh --execute SERVICE BUNDLE_ID       # run one scoped reset
#
# Run only on a dedicated test account. Resetting TCC revokes grants the
# user may rely on; there is no undo and no `tccutil list` to inspect first.
set -euo pipefail

BUNDLE="com.opencapture.app"
SERVICES="ScreenCapture Microphone Camera Accessibility ListenEvent"

print_recipes() {
  echo "Scoped TCC reset recipes for $BUNDLE (test account only):"
  for service in $SERVICES; do
    echo "  tccutil reset $service $BUNDLE"
  done
  echo
  echo "Nothing was executed. Re-run with '--execute SERVICE BUNDLE_ID' to run one."
}

if [[ ${1:-} != "--execute" ]]; then
  print_recipes
  exit 0
fi

service="${2:-}"
bundle="${3:-}"
if [[ -z "$service" || -z "$bundle" ]]; then
  echo "usage: tcc-reset.sh --execute SERVICE BUNDLE_ID" >&2
  exit 2
fi
allowed=0
for candidate in $SERVICES; do
  if [[ "$candidate" == "$service" ]]; then
    allowed=1
  fi
done
if [[ "$allowed" != 1 ]]; then
  echo "refusing unknown service '$service' (allowed: $SERVICES)" >&2
  exit 2
fi
echo "Resetting $service for $bundle in 5s (Ctrl-C to abort)..."
sleep 5
tccutil reset "$service" "$bundle"
