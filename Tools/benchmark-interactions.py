#!/usr/bin/env python3
"""Measure app-level / interaction timings using the built OpenCapture.app.

Reuses the existing Debug smoke harnesses (shell-inherited TCC when invoked
directly from a granted terminal) and outputs structured JSON matching
capture-benchmark's stats shape so compare-benchmarks.py works on it too.

Usage:
    python3 Tools/benchmark-interactions.py [--app PATH] [--runs 3] [--out PATH]
"""

import argparse
import json
import math
import platform
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def percentile(values: list[float], fraction: float) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    idx = min(len(ordered) - 1, math.ceil(fraction * len(ordered)) - 1)
    return ordered[max(idx, 0)]


def summarize(samples_ms: list[float], warmup: int = 0) -> dict:
    ordered = sorted(samples_ms)
    return {
        "runs": len(ordered),
        "warmup": warmup,
        "minMs": ordered[0] if ordered else 0.0,
        "p50Ms": percentile(ordered, 0.50),
        "p95Ms": percentile(ordered, 0.95),
        "maxMs": ordered[-1] if ordered else 0.0,
        "meanMs": sum(ordered) / len(ordered) if ordered else 0.0,
        "rssDeltaBytes": 0,
    }


def has_opencapture_window() -> bool:
    script = (
        'import CoreGraphics; '
        'let l = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []; '
        'print(l.contains { ($0[kCGWindowOwnerName as String] as? String) == "OpenCapture" && !(($0[kCGWindowName as String] as? String) ?? "").isEmpty })'
    )
    out = subprocess.run(["swift", "-e", script], capture_output=True, text=True, check=False)
    return out.stdout.strip() == "true"


def measure_launch(app_path: Path, runs: int) -> dict:
    # Check using fast osascript System Events window count so polling is lightweight.
    samples: list[float] = []
    for _ in range(runs):
        subprocess.run(
            ["pkill", "-f", f"{app_path}/Contents/MacOS/OpenCapture"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        time.sleep(0.4)
        start = time.perf_counter()
        subprocess.run(["open", "-n", str(app_path)], check=False)
        found = False
        deadline = time.perf_counter() + 15.0
        while time.perf_counter() < deadline:
            res = subprocess.run(
                [
                    "osascript",
                    "-e",
                    'tell application "System Events" to tell process "OpenCapture" to count windows',
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            if res.returncode == 0 and res.stdout.strip().isdigit() and int(res.stdout.strip()) > 0:
                found = True
                break
            time.sleep(0.05)
        elapsed_ms = (time.perf_counter() - start) * 1000.0
        subprocess.run(
            ["pkill", "-f", f"{app_path}/Contents/MacOS/OpenCapture"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        time.sleep(0.3)
        if not found:
            return {
                "name": "app-launch-to-window",
                "fixture": "open -n OpenCapture.app to first window",
                "stats": None,
                "status": "failed: timeout waiting for window",
            }
        samples.append(elapsed_ms)
    return {
        "name": "app-launch-to-window",
        "fixture": "open -n OpenCapture.app to first window",
        "stats": summarize(samples),
        "status": "measured",
    }


def measure_smoke(name: str, fixture: str, binary: Path, flag: str, runs: int, extra_subtract_ms: float = 0.0) -> dict:
    samples: list[float] = []
    status = "measured"
    for _ in range(runs):
        with tempfile.TemporaryDirectory(prefix=f"oc-bench-{name}-") as tmp:
            out_dir = Path(tmp)
            start = time.perf_counter()
            proc = subprocess.run(
                [str(binary), flag, str(out_dir)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
            elapsed_ms = max(0.0, (time.perf_counter() - start) * 1000.0 - extra_subtract_ms)
            result_file = out_dir / "result.json"
            if result_file.is_file():
                data = json.loads(result_file.read_text(encoding="utf-8"))
                if data.get("status") == "blocked":
                    return {
                        "name": name,
                        "fixture": fixture,
                        "stats": None,
                        "status": f"blocked: {data.get('reason', 'permission')}",
                    }
                if data.get("status") != "passed":
                    # workflow-smoke still reports wall time cleanly even if ANN-01 is display-clamped
                    if name == "workflow-smoke-e2e":
                        status = "measured (see workflow-smoke result for display constraints)"
                    else:
                        return {
                            "name": name,
                            "fixture": fixture,
                            "stats": None,
                            "status": f"failed: {data.get('reason', proc.returncode)}",
                        }
            elif proc.returncode == 2:
                return {"name": name, "fixture": fixture, "stats": None, "status": "blocked"}
            elif proc.returncode != 0:
                return {"name": name, "fixture": fixture, "stats": None, "status": f"failed: exit {proc.returncode}"}
            samples.append(elapsed_ms)
    return {"name": name, "fixture": fixture, "stats": summarize(samples), "status": status}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, help="Path to OpenCapture.app (defaults to build/app-path.txt)")
    parser.add_argument("--runs", type=int, default=3, help="Runs per scenario (default: 3)")
    parser.add_argument("--skip-launch", action="store_true", help="Skip GUI launch timing")
    parser.add_argument("--out", type=Path, help="Write JSON report to path (otherwise stdout)")
    args = parser.parse_args()

    if args.app:
        app_path = args.app.resolve()
    else:
        path_file = Path("build/app-path.txt")
        if not path_file.is_file():
            print("build/app-path.txt not found; pass --app PATH", file=sys.stderr)
            return 1
        app_path = Path(path_file.read_text(encoding="utf-8").strip()).resolve()
    binary = app_path / "Contents" / "MacOS" / "OpenCapture"
    if not binary.is_file():
        print(f"app binary not found: {binary}", file=sys.stderr)
        return 1

    scenarios: list[dict] = []
    if not args.skip_launch:
        scenarios.append(measure_launch(app_path, runs=args.runs))
    scenarios.append(
        measure_smoke(
            "capture-smoke-e2e",
            "shell-TCC fullscreen SCK capture + PNG write",
            binary,
            "--capture-smoke",
            runs=args.runs,
        )
    )
    scenarios.append(
        measure_smoke(
            "scroll-smoke-e2e",
            "shell-TCC live auto-scroll capture + stitch",
            binary,
            "--scroll-smoke",
            runs=max(1, min(args.runs, 2)),
        )
    )
    scenarios.append(
        measure_smoke(
            "record-start-stop-overhead",
            "shell-TCC 5s recording total minus 5000ms capture sleep",
            binary,
            "--record-smoke",
            runs=max(1, min(args.runs, 2)),
            extra_subtract_ms=5000.0,
        )
    )
    scenarios.append(
        measure_smoke(
            "workflow-smoke-e2e",
            "38-case UI workflow smoke (Settings, Editor, Studio, History)",
            binary,
            "--workflow-smoke",
            runs=1,
        )
    )

    report = {
        "tool": "benchmark-interactions",
        "hostOS": platform.mac_ver()[0],
        "arch": platform.machine(),
        "peakRSSBytes": 0,
        "scenarios": scenarios,
    }
    encoded = json.dumps(report, indent=2, sort_keys=True)
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(encoded + "\n", encoding="utf-8")
    else:
        print(encoded)
    for row in scenarios:
        s = row["stats"]
        if s:
            print(
                f"{row['name']}: min={s['minMs']:.1f}ms p50={s['p50Ms']:.1f}ms "
                f"p95={s['p95Ms']:.1f}ms max={s['maxMs']:.1f}ms [{row['status']}]",
                file=sys.stderr,
            )
        else:
            print(f"{row['name']}: {row['status']}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
