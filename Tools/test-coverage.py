#!/usr/bin/env python3
"""Run the authoritative logic/golden suites with isolated LLVM profiling."""

import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import tomllib

from coverage_report import html_ignore_regex


def run(command, root, output=None):
    print("+ " + shlex.join(map(str, command)), flush=True)
    if output is None:
        subprocess.run(command, cwd=root, check=True)
    else:
        with output.open("w") as destination:
            subprocess.run(command, cwd=root, stdout=destination, check=True)


def main():
    root = pathlib.Path(__file__).resolve().parents[1]
    output = root / "build/coverage/libraries"
    scratch = root / "build/coverage/package"
    output.mkdir(parents=True, exist_ok=True)
    config = tomllib.loads((root / "mise.toml").read_text())
    command = shlex.split(config["tasks"]["test"]["run"])
    if "--filter" in command:
        golden = shlex.split(config["tasks"]["test-golden"]["run"])
        index = command.index("--filter") + 1
        command[index] = f"({command[index]})|({golden[golden.index('--filter') + 1]})"
    elif "--skip" in command:
        index = command.index("--skip") + 1
        skip_tokens = [tok for tok in command[index].split("|") if "golden" not in tok.lower()]
        if skip_tokens:
            command[index] = "|".join(skip_tokens)
        else:
            del command[index - 1 : index + 1]
    command.extend(["--enable-code-coverage", "--scratch-path", str(scratch)])
    run(command, root)
    exported = pathlib.Path(subprocess.check_output(
        ["swift", "test", "--scratch-path", str(scratch), "--show-codecov-path"], cwd=root, text=True).strip())
    if not exported.is_file():
        raise RuntimeError("SwiftPM produced no coverage export")
    shutil.copyfile(exported, output / "llvm.json")
    binary_dir = pathlib.Path(subprocess.check_output(
        ["swift", "build", "--scratch-path", str(scratch), "--show-bin-path"], cwd=root, text=True).strip())
    name = exported.stem + "PackageTests"
    binary = binary_dir / f"{name}.xctest/Contents/MacOS/{name}"
    profile = exported.parent / "default.profdata"
    if not binary.is_file() or not profile.is_file():
        raise RuntimeError("Missing matching test binary/profile")
    run(["xcrun", "llvm-cov", "export", str(binary), "--instr-profile", str(profile), "--format=lcov"],
        root, output / "coverage.lcov")
    run(["xcrun", "llvm-cov", "show", str(binary), "--instr-profile", str(profile), "--format=html",
          "--output-dir", str(output / "html"), "--ignore-filename-regex", html_ignore_regex()], root)
    run([sys.executable, "-B", str(root / "Tools/coverage_report.py"), str(exported),
         "--scope", "libraries", "--output", str(output)], root)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a") as destination:
            destination.write((output / "summary.md").read_text())
    print(f"Coverage artifacts: {output}")


if __name__ == "__main__":
    main()
