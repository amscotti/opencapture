#!/bin/bash
# doctor: print and validate the toolchain baseline.
# Default mode requires supported host/Xcode/Swift floor and pinned tools,
# warning on newer patch/build differences. Pass --strict (or set
# OC_DOCTOR_STRICT=1) to enforce exact Tools/expected-versions.env parity.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/Tools/expected-versions.env"

strict="${OC_DOCTOR_STRICT:-0}"
for arg in "$@"; do
  case "$arg" in
    --strict) strict=1 ;;
    *)
      echo "usage: Tools/doctor.sh [--strict]" >&2
      exit 2
      ;;
  esac
done

failures=0
warnings=0

version_ge() {
  local a="$1" b="$2"
  local IFS=.
  local -a va vb
  read -r -a va <<< "$a"
  read -r -a vb <<< "$b"
  local max="${#va[@]}"
  if [[ "${#vb[@]}" -gt "$max" ]]; then
    max="${#vb[@]}"
  fi
  local i ai bi
  for ((i = 0; i < max; i++)); do
    ai="${va[i]:-0}"
    bi="${vb[i]:-0}"
    if ((10#$ai > 10#$bi)); then
      return 0
    elif ((10#$ai < 10#$bi)); then
      return 1
    fi
  done
  return 0
}

check_exact() {
  local name="$1" expected="$2" actual="$3" hint="${4:-}"
  if [[ "$expected" == "$actual" ]]; then
    echo "ok   $name: $actual"
  else
    echo "FAIL $name: expected '$expected', got '${actual:-missing}'${hint:+ ($hint)}"
    failures=$((failures + 1))
  fi
}

check_tool() {
  local name="$1" expected="$2" actual="$3" hint="${4:-run 'mise install'}"
  if [[ -z "$actual" ]]; then
    echo "FAIL $name: missing ($hint)"
    failures=$((failures + 1))
  elif [[ "$expected" == "$actual" ]]; then
    echo "ok   $name: $actual"
  elif [[ "$strict" == 1 ]]; then
    echo "FAIL $name: expected '$expected', got '$actual' ($hint)"
    failures=$((failures + 1))
  else
    echo "WARN $name: got '$actual', CI pins '$expected' ($hint)"
    warnings=$((warnings + 1))
  fi
}

echo "== host =="
sw_vers
arch="$(uname -m)"
echo "arch: $arch"
if [[ "$arch" != "arm64" ]]; then
  echo "FAIL host arch: Apple silicon (arm64) is required, got '$arch'"
  failures=$((failures + 1))
fi

dev_dir="$(xcode-select -p 2>/dev/null || true)"
echo "developer dir: ${dev_dir:-unset}"
has_xcode=1
if [[ -z "$dev_dir" || ! -d "$dev_dir" ]]; then
  echo "FAIL xcode: no developer dir selected (install Xcode and run sudo xcode-select -s /Applications/Xcode.app/Contents/Developer)"
  failures=$((failures + 1))
  has_xcode=0
elif [[ "$dev_dir" == *CommandLineTools* ]] || ! xcodebuild -version >/dev/null 2>&1; then
  echo "FAIL xcode: full Xcode is required, not Command Line Tools ($dev_dir). Run sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  failures=$((failures + 1))
  has_xcode=0
fi

echo "== Xcode / Swift =="
if [[ "$has_xcode" == 1 ]]; then
  xcode_out="$(xcodebuild -version 2>/dev/null || true)"
  xcode_build="$(printf '%s\n' "$xcode_out" | sed -n 's/^Build version //p' | head -1)"
  xcode_version="$(printf '%s\n' "$xcode_out" | sed -n '1s/^Xcode //p' | head -1)"
  swift_version="$(xcrun swift --version 2>&1 | sed -n 's/.*Apple Swift version \([0-9.]*\).*/\1/p' | head -1 || true)"
  sdk_path="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
  format_version="$(xcrun swift-format --version 2>&1 | tail -1 || true)"
else
  xcode_build=""
  xcode_version=""
  swift_version=""
  sdk_path=""
  format_version=""
fi

if [[ "$strict" == 1 ]]; then
  check_exact "xcode build" "$EXPECTED_XCODE_BUILD" "$xcode_build"
  check_exact "xcode version" "$EXPECTED_XCODE_VERSION" "$xcode_version"
  check_exact "swift" "$EXPECTED_SWIFT_VERSION" "$swift_version"
else
  if [[ -z "$xcode_version" ]]; then
    echo "FAIL xcode version: unavailable (install Xcode >= $EXPECTED_XCODE_VERSION)"
    failures=$((failures + 1))
  elif [[ "$xcode_version" == "$EXPECTED_XCODE_VERSION" ]]; then
    echo "ok   xcode version: $xcode_version"
  elif version_ge "$xcode_version" "$EXPECTED_XCODE_VERSION"; then
    echo "WARN xcode version: got '$xcode_version', CI pins '$EXPECTED_XCODE_VERSION'"
    warnings=$((warnings + 1))
  else
    echo "FAIL xcode version: expected >= '$EXPECTED_XCODE_VERSION', got '$xcode_version'"
    failures=$((failures + 1))
  fi

  if [[ -z "$xcode_build" ]]; then
    echo "FAIL xcode build: unavailable"
    failures=$((failures + 1))
  elif [[ "$xcode_build" == "$EXPECTED_XCODE_BUILD" ]]; then
    echo "ok   xcode build: $xcode_build"
  else
    echo "WARN xcode build: got '$xcode_build', CI pins '$EXPECTED_XCODE_BUILD'"
    warnings=$((warnings + 1))
  fi

  swift_floor="${EXPECTED_SWIFT_VERSION%.*}"
  if [[ -z "$swift_version" ]]; then
    echo "FAIL swift: unavailable (expected >= $swift_floor)"
    failures=$((failures + 1))
  elif [[ "$swift_version" == "$EXPECTED_SWIFT_VERSION" ]]; then
    echo "ok   swift: $swift_version"
  elif version_ge "$swift_version" "$swift_floor"; then
    echo "WARN swift: got '$swift_version', CI pins '$EXPECTED_SWIFT_VERSION'"
    warnings=$((warnings + 1))
  else
    echo "FAIL swift: expected >= '$swift_floor', got '$swift_version'"
    failures=$((failures + 1))
  fi
fi

if [[ -n "$sdk_path" && -d "$sdk_path" ]]; then
  echo "ok   macos sdk: $sdk_path"
else
  echo "FAIL macos sdk missing: ${sdk_path:-unavailable}"
  failures=$((failures + 1))
fi

echo "== formatter / tools =="
check_tool "swift-format" "$EXPECTED_SWIFT_FORMAT_VERSION" "$format_version" "ships with Xcode"
xcodegen_version="$(xcodegen --version 2>/dev/null | sed -n 's/.*Version: //p' | head -1 || true)"
swiftlint_version="$(swiftlint version 2>/dev/null | head -1 || true)"
xcbeautify_version="$(xcbeautify --version 2>/dev/null | tail -1 || true)"
check_tool "xcodegen" "$EXPECTED_XCODEGEN_VERSION" "$xcodegen_version" "run 'mise install' or 'brew install xcodegen'"
check_tool "swiftlint" "$EXPECTED_SWIFTLINT_VERSION" "$swiftlint_version" "run 'mise install' or 'brew install swiftlint'"
check_tool "xcbeautify" "$EXPECTED_XCBEAUTIFY_VERSION" "$xcbeautify_version" "run 'mise install' or 'brew install xcbeautify'"

echo "== deployment target =="
package_target="$(sed -n 's/.*\.macOS(\.v\([0-9]*\)).*/\1/p' "$ROOT/Package.swift" | head -1 || true)"
check_exact "package macos floor" "${EXPECTED_MACOS_DEPLOYMENT_TARGET%%.*}" "$package_target"
project_target="$(grep -m1 'MACOSX_DEPLOYMENT_TARGET' "$ROOT/project.yml" | sed -n 's/.*"\([0-9.]*\)".*/\1/p' || true)"
check_exact "project macos floor" "$EXPECTED_MACOS_DEPLOYMENT_TARGET" "$project_target"

if [[ "$failures" -gt 0 ]]; then
  echo "doctor: $failures failure(s), $warnings warning(s)"
  exit 1
fi
if [[ "$warnings" -gt 0 ]]; then
  echo "doctor: passed with $warnings warning(s) (pass --strict for exact CI pin check)"
else
  echo "doctor: all checks passed"
fi
