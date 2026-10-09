#!/bin/bash
# doctor: print and validate the toolchain baseline.
# Fails when the selected Xcode/Swift/SDK/formatter or pinned tools mismatch.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/Tools/expected-versions.env"

failures=0
check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "ok   $name: $actual"
  else
    echo "FAIL $name: expected '$expected', got '$actual'"
    failures=$((failures + 1))
  fi
}

echo "== host =="
sw_vers
echo "arch: $(uname -m)"
echo "developer dir: $(xcode-select -p)"

echo "== Xcode / Swift =="
xcode_build="$(xcodebuild -version | sed -n 's/^Build version //p')"
xcode_version="$(xcodebuild -version | sed -n '1s/^Xcode //p')"
check "xcode build" "$EXPECTED_XCODE_BUILD" "$xcode_build"
check "xcode version" "$EXPECTED_XCODE_VERSION" "$xcode_version"
swift_version="$(xcrun swift --version 2>&1 | sed -n 's/.*Apple Swift version \([0-9.]*\).*/\1/p' | head -1)"
check "swift" "$EXPECTED_SWIFT_VERSION" "$swift_version"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
if [[ -d "$sdk_path" ]]; then
  echo "ok   macos sdk: $sdk_path"
else
  echo "FAIL macos sdk missing: $sdk_path"
  failures=$((failures + 1))
fi

echo "== formatter / tools =="
format_version="$(xcrun swift-format --version 2>&1 | tail -1)"
check "swift-format" "$EXPECTED_SWIFT_FORMAT_VERSION" "$format_version"
check "xcodegen" "$EXPECTED_XCODEGEN_VERSION" "$(xcodegen --version 2>&1 | sed -n 's/.*Version: //p')"
check "swiftlint" "$EXPECTED_SWIFTLINT_VERSION" "$(swiftlint version 2>/dev/null)"
check "xcbeautify" "$EXPECTED_XCBEAUTIFY_VERSION" "$(xcbeautify --version 2>&1 | tail -1)"

echo "== deployment target =="
package_target="$(sed -n 's/.*\.macOS(\.v\([0-9]*\)).*/\1/p' "$ROOT/Package.swift" | head -1)"
check "package macos floor" "${EXPECTED_MACOS_DEPLOYMENT_TARGET%%.*}" "$package_target"
project_target="$(grep -m1 'MACOSX_DEPLOYMENT_TARGET' "$ROOT/project.yml" | sed -n 's/.*"\([0-9.]*\)".*/\1/p')"
check "project macos floor" "$EXPECTED_MACOS_DEPLOYMENT_TARGET" "$project_target"

if [[ "$failures" -gt 0 ]]; then
  echo "doctor: $failures mismatch(es)"
  exit 1
fi
echo "doctor: all checks passed"
