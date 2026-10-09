#!/usr/bin/env python3
"""Run a Debug harness as a bundle and interpret its durable result.

LaunchServices, rather than a loose executable, owns the TCC identity.
A missing/incomplete result is a failure. Only the harness may report
an unavailable display/permission as blocked.
"""

import json
import os
import pathlib
import subprocess
import sys


def stop_timed_out_harness(app, flag, directory):
    """Terminate only the launch with this exact harness flag/result root."""
    binary = str(app / "Contents/MacOS/OpenCapture")
    expected = f"{binary} {flag} {directory}"
    listing = subprocess.run(
        ["ps", "-axo", "pid=,args="], capture_output=True, text=True, check=False
    )
    for line in listing.stdout.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and fields[1] == expected:
            subprocess.run(["kill", "-TERM", fields[0]], check=False)


def main():
    if len(sys.argv) not in (5, 6):
        print("usage: run-app-harness.py APP FLAG RESULT_DIR TIMEOUT_SECONDS [RESULT_FILENAME]", file=sys.stderr)
        return 1
    app = pathlib.Path(sys.argv[1]).resolve()
    flag = sys.argv[2]
    directory = pathlib.Path(sys.argv[3]).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    result_path = directory / (sys.argv[5] if len(sys.argv) == 6 else "result.json")
    result_path.unlink(missing_ok=True)
    command = [
        "open", "-n", "-W", "--stdout", str(directory / "stdout.log"),
        "--stderr", str(directory / "stderr.log"), str(app),
        "--args", flag, str(directory),
    ]
    if profile := os.environ.get("OC_COVERAGE_PROFILE_FILE"):
        command[1:1] = ["--env", f"LLVM_PROFILE_FILE={profile}"]
    if os.environ.get("OC_REQUEST_CAPTURE_PERMISSION") == "1":
        command[1:1] = ["--env", "OC_REQUEST_CAPTURE_PERMISSION=1"]
    if os.environ.get("OC_REQUEST_SCROLL_PERMISSION") == "1":
        command[1:1] = ["--env", "OC_REQUEST_SCROLL_PERMISSION=1"]
    try:
        launch = subprocess.run(command, timeout=float(sys.argv[4]), check=False)
    except subprocess.TimeoutExpired:
        stop_timed_out_harness(app, flag, directory)
        print(f"FAILED: {flag} timed out", file=sys.stderr)
        return 1
    if not result_path.is_file():
        print(f"FAILED: {flag} produced no result (open exit={launch.returncode})", file=sys.stderr)
        return 1
    try:
        result = json.loads(result_path.read_text())
    except (OSError, ValueError) as error:
        print(f"FAILED: {flag} unreadable result: {error}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2))
    if launch.returncode == 0 and result.get("status") == "passed":
        return 0
    if result.get("status") == "blocked":
        print(f"blocked: {flag}: {result.get('reason', 'see result file')}", file=sys.stderr)
        return 2
    print(f"FAILED: {flag} during {result.get('activeCase') or 'validation'}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
