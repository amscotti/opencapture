#!/usr/bin/env python3
"""Kill the bundle-launched recording fixture and verify reconciliation."""

import json
import os
import pathlib
import signal
import subprocess
import sys
import time


def owned_pid(app, directory):
    path = directory / "pid.json"
    if not path.is_file():
        return None
    pid = json.loads(path.read_text())
    if not isinstance(pid, int) or pid <= 1:
        return None
    process = subprocess.run(
        ["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True, check=False
    )
    expected = f"{app}/Contents/MacOS/OpenCapture --record-smoke {directory}"
    return pid if process.stdout.strip() == expected else None


def main():
    app = pathlib.Path(sys.argv[1]).resolve()
    directory = pathlib.Path(sys.argv[2]).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    launch = subprocess.Popen([
        "open", "-n", "-W", "--stdout", str(directory / "stdout.log"),
        "--stderr", str(directory / "stderr.log"), str(app),
        "--args", "--record-smoke", str(directory),
    ])
    pid = None
    try:
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            result_path = directory / "result.json"
            if result_path.is_file():
                result = json.loads(result_path.read_text())
                print(json.dumps(result, indent=2))
                if result.get("status") == "blocked":
                    print(f"blocked: {result.get('reason')}", file=sys.stderr)
                    return 2
                print("FAILED: recording completed/exited before the crash fixture started", file=sys.stderr)
                return 1
            pid = owned_pid(app, directory)
            if pid and list((directory / "staging").rglob("in-progress.json")):
                break
            if launch.poll() is not None:
                print("FAILED: recording launch exited without an in-progress marker", file=sys.stderr)
                return 1
            time.sleep(0.1)
        else:
            print("FAILED: timed out waiting for the recording marker", file=sys.stderr)
            return 1
        print("test-crash-recovery: killing the dedicated recording fixture")
        os.kill(pid, signal.SIGKILL)
        launch.wait(timeout=10)
        helper = pathlib.Path(__file__).with_name("run-app-harness.py")
        reconcile = subprocess.run([
            sys.executable, str(helper), str(app), "--reconcile-smoke", str(directory), "60", "reconcile.json"
        ], check=False)
        if reconcile.returncode != 0:
            return reconcile.returncode
        result = json.loads((directory / "reconcile.json").read_text())
        # Quarantined staging keeps its bytes AND its in-progress marker
        # by design (recovery preserves evidence); the invariant is that
        # no LIVE staging directory is left resumable.
        markers = [
            m for m in (directory / "staging").rglob("in-progress.json")
            if "quarantine" not in m.relative_to(directory).parts
        ]
        passed = bool(result.get("dispositions")) and not markers and not (directory / "record-smoke.mp4").exists()
        print(f"test-crash-recovery: {'passed' if passed else 'FAILED'}")
        return 0 if passed else 1
    finally:
        pid = owned_pid(app, directory)
        if pid:
            os.kill(pid, signal.SIGTERM)
        if launch.poll() is None:
            launch.terminate()


if __name__ == "__main__":
    sys.exit(main())
