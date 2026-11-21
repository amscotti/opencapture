#!/bin/bash
# probe-disk-full: mount a tiny full volume and run DiskFullTests against it.
# Evidence probe for the release robustness gate; not part of `verify`
# (it mounts a disk image). Exit 0 passes, anything else fails.
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
VOLUME_NAME="OCFULL"
DMG="$ROOT/build/ocfull.dmg"
MOUNT="/Volumes/$VOLUME_NAME"

mkdir -p "$ROOT/build"
rm -f "$DMG"
echo "probe-disk-full: creating 8 MB image"
hdiutil create -size 8m -fs HFS+ -volname "$VOLUME_NAME" "$DMG" >/dev/null
echo "probe-disk-full: attaching"
hdiutil attach "$DMG" -mountpoint "$MOUNT" -nobrowse >/dev/null

cleanup() {
  hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "probe-disk-full: writing sentinel + filling the volume"
printf 'prior-bytes-keep-me' > "$MOUNT/prior.txt"
set +e
i=0
while [ "$i" -lt 64 ]; do
  head -c 262144 /dev/zero >> "$MOUNT/filler.bin" 2>/dev/null || break
  i=$((i + 1))
done
set -e
df -h "$MOUNT" | tail -1

echo "probe-disk-full: running DiskFullTests"
cd "$ROOT"
OC_DISKFULL_VOLUME="$MOUNT" swift test -Xswiftc -warnings-as-errors --filter 'DiskFullTests' 2>&1 | tail -8
