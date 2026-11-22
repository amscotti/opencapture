#!/usr/bin/env python3
"""Measure the real native fixture, including App orchestration, locally."""

import pathlib
import os
import shutil
import subprocess
import sys

from coverage_report import html_ignore_regex


def run(command, output=None, env=None):
    print("+ " + " ".join(map(str, command)), flush=True)
    if output is None:
        subprocess.run(command, check=True, env=env)
    else:
        with output.open("w") as destination:
            subprocess.run(command, stdout=destination, check=True, env=env)


def main():
    root = pathlib.Path(__file__).resolve().parents[1]
    output = root / "build/coverage/native"
    derived = root / "build/CoverageDerivedData"
    output.mkdir(parents=True, exist_ok=True)
    profiles = output / "profiles"
    if profiles.exists():
        shutil.rmtree(profiles)
    profiles.mkdir()
    run(["mise", "run", "generate"])
    run(["xcodebuild", "-project", str(root / "OpenCapture.xcodeproj"), "-scheme", "OpenCapture",
         "-configuration", "Debug", "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", str(derived),
         "ENABLE_CODE_COVERAGE=YES", "CLANG_ENABLE_CODE_COVERAGE=YES",
         "OTHER_SWIFT_FLAGS=$(inherited) -profile-generate -profile-coverage-mapping",
         "OTHER_LDFLAGS=$(inherited) -fprofile-instr-generate", "build"], output / "build.log")
    app = derived / "Build/Products/Debug/OpenCapture.app"
    run(["codesign", "--verify", "--deep", str(app)])
    environment = os.environ.copy()
    environment["OC_COVERAGE_PROFILE_FILE"] = str(profiles / "%m-%p.profraw")
    workflow = subprocess.run(
        [sys.executable, "-B", str(root / "Tools/run-app-harness.py"), str(app), "--workflow-smoke",
         str(output / "workflow"), "180"],
        env=environment, check=False)
    if workflow.returncode == 2:
        print("blocked: native workflow fixture blocked (display/session)", file=sys.stderr)
        raise SystemExit(2)
    if workflow.returncode != 0:
        raise SystemExit(workflow.returncode)
    raw = list(profiles.glob("*.profraw"))
    if not raw:
        raise RuntimeError("The instrumented app produced no LLVM profiles")
    merged = output / "native.profdata"
    run(["xcrun", "llvm-profdata", "merge", "--sparse", *map(str, raw), "-o", str(merged)])
    binary = app / "Contents/MacOS/OpenCapture.debug.dylib"
    main_binary = app / "Contents/MacOS/OpenCapture"
    objects = [str(binary), "--object", str(main_binary)]
    run(["xcrun", "llvm-cov", "export", *objects, "--instr-profile", str(merged)], output / "llvm.json")
    run(["xcrun", "llvm-cov", "export", *objects, "--instr-profile", str(merged), "--format=lcov"], output / "coverage.lcov")
    run(["xcrun", "llvm-cov", "show", *objects, "--instr-profile", str(merged), "--format=html",
         "--output-dir", str(output / "html"), "--ignore-filename-regex",
          html_ignore_regex()], output / "html.log")
    run([sys.executable, "-B", str(root / "Tools/coverage_report.py"), str(output / "llvm.json"),
         "--scope", "native-workflow", "--output", str(output)])


if __name__ == "__main__":
    main()
