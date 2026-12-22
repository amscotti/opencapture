#!/usr/bin/env python3
"""Compare two capture-benchmark JSON reports and flag regressions.

Usage:
    python3 Tools/compare-benchmarks.py baseline.json current.json [--threshold 15] [--fail-on-regression]
"""

import argparse
import json
import sys
from pathlib import Path


def load_report(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def fmt_ms(value: float | None) -> str:
    return "-" if value is None else f"{value:.3f}"


def fmt_rss(value: int | None) -> str:
    if value is None:
        return "-"
    return f"{value / 1_048_576:+.2f} MB"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path, help="Baseline benchmark JSON path")
    parser.add_argument("current", type=Path, help="Current benchmark JSON path")
    parser.add_argument(
        "--threshold",
        type=float,
        default=15.0,
        help="Regression threshold percentage on p50 (default: 15.0)",
    )
    parser.add_argument(
        "--min-delta-ms",
        type=float,
        default=0.25,
        help="Ignore sub-millisecond jitter below this absolute p50 delta (default: 0.25)",
    )
    parser.add_argument(
        "--fail-on-regression",
        action="store_true",
        help="Exit non-zero if any scenario regresses past threshold",
    )
    args = parser.parse_args()

    baseline = {s["name"]: s for s in load_report(args.baseline).get("scenarios", [])}
    current = {s["name"]: s for s in load_report(args.current).get("scenarios", [])}
    names = sorted(set(baseline) | set(current))

    print("| Scenario | Baseline p50 (ms) | Current p50 (ms) | p50 Delta | Current p95 (ms) | RSS Delta | Status |")
    print("| --- | ---: | ---: | ---: | ---: | ---: | --- |")

    regressions: list[str] = []
    for name in names:
        base = baseline.get(name)
        curr = current.get(name)
        if curr is None:
            print(f"| `{name}` | - | - | - | - | - | removed |")
            continue
        curr_stats = curr.get("stats")
        if curr_stats is None:
            print(f"| `{name}` | - | - | - | - | - | {curr.get('status', 'skipped')} |")
            continue
        base_stats = base.get("stats") if base else None
        if base_stats is None:
            print(
                f"| `{name}` | - | {fmt_ms(curr_stats['p50Ms'])} | new | "
                f"{fmt_ms(curr_stats.get('p95Ms'))} | {fmt_rss(curr_stats.get('rssDeltaBytes'))} | new |"
            )
            continue

        base_p50 = base_stats["p50Ms"]
        curr_p50 = curr_stats["p50Ms"]
        delta_ms = curr_p50 - base_p50
        delta_pct = (delta_ms / base_p50 * 100.0) if base_p50 > 0 else 0.0
        status = "ok"
        if delta_pct > args.threshold and delta_ms >= args.min_delta_ms:
            status = "REGRESSION"
            regressions.append(f"{name}: {delta_pct:+.1f}% ({delta_ms:+.3f} ms)")
        elif delta_pct < -args.threshold and delta_ms <= -args.min_delta_ms:
            status = "faster"

        print(
            f"| `{name}` | {fmt_ms(base_p50)} | {fmt_ms(curr_p50)} | "
            f"{delta_pct:+.1f}% ({delta_ms:+.3f} ms) | {fmt_ms(curr_stats.get('p95Ms'))} | "
            f"{fmt_rss(curr_stats.get('rssDeltaBytes'))} | {status} |"
        )

    if regressions:
        print(f"\nRegressions (>{args.threshold:.1f}% and >={args.min_delta_ms:.2f} ms):")
        for item in regressions:
            print(f"- {item}")
        if args.fail_on_regression:
            return 1
    else:
        print("\nNo regressions exceeded threshold.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
