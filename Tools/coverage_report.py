#!/usr/bin/env python3
"""Summarize LLVM coverage of shipping code without hiding uncovered logic."""

import argparse
import json
import pathlib
import re
import subprocess


METRICS = ("lines", "functions", "regions")
DEBUG_HARNESSES = {
    "App/CaptureSmoke.swift", "App/RecordSmoke.swift", "App/ReconcileSmoke.swift", "App/ScrollSmoke.swift",
    "Sources/OCUIEditor/EditorLayoutProbe.swift",
}


def html_ignore_regex():
    paths = [re.escape("/" + path) + "$" for path in sorted(DEBUG_HARNESSES)]
    paths.append(r"/App/WorkflowSmoke[^/]*\.swift$")
    return r"(/Tests/|/Tools/|/\.build/|/build/|" + "|".join(paths) + ")"


def shipping_path(filename, root):
    path = pathlib.Path(filename)
    if not path.is_absolute():
        path = root / path
    try:
        relative = path.resolve().relative_to(root.resolve())
    except ValueError:
        return None
    if not relative.parts:
        return None
    if relative.as_posix() in DEBUG_HARNESSES:
        return None
    if relative.parts[0] == "Sources" and len(relative.parts) >= 3 and relative.suffix == ".swift":
        return relative.as_posix()
    if relative.parts[0] == "App" and relative.suffix == ".swift":
        if relative.name.startswith("WorkflowSmoke"):
            return None
        return relative.as_posix()
    return None


def counts(summary, label):
    result = {}
    for metric in METRICS:
        value = summary.get(metric)
        if not isinstance(value, dict):
            raise ValueError(f"{label}: missing {metric} counts")
        total, covered = value.get("count"), value.get("covered")
        if (type(total) is not int or type(covered) is not int
                or total < 0 or not 0 <= covered <= total):
            raise ValueError(f"{label}: invalid {metric} counts")
        result[metric] = {"count": total, "covered": covered}
    return result


def percentage(value):
    return round(value["covered"] * 100 / value["count"], 2) if value["count"] else None


def aggregate(rows):
    result = {key: {"count": 0, "covered": 0} for key in METRICS}
    for row in rows:
        for key in METRICS:
            for count in ("count", "covered"):
                result[key][count] += row[key][count]
    for value in result.values():
        value["percent"] = percentage(value)
    return result


def summarize(payload, root, manifest, scope):
    major = str(payload.get("version", "")).split(".")[0]
    if payload.get("type") != "llvm.coverage.json.export" or major not in ("2", "3"):
        raise ValueError("Unsupported LLVM coverage schema")
    data = payload.get("data")
    if not isinstance(data, list) or not data:
        raise ValueError("Empty LLVM coverage data")
    files, uncovered, seen = [], [], set()
    for section in data:
        for item in section.get("files", []):
            relative = shipping_path(item["filename"], root)
            if relative is None or (scope == "libraries" and relative.startswith("App/")):
                continue
            if relative in seen:
                raise ValueError(f"Duplicate file coverage mapping: {relative}")
            seen.add(relative)
            module = pathlib.PurePosixPath(relative).parts[1] if relative.startswith("Sources/") else "App"
            target = manifest["targets"].get(module)
            if target is None:
                raise ValueError(f"Unknown shipping target: {module}")
            row = {"path": relative, "module": module, "layer": target["layer"], **counts(item["summary"], relative)}
            for key in METRICS:
                row[key]["percent"] = percentage(row[key])
            files.append(row)
        for function in section.get("functions", []):
            if function.get("count") != 0 or not function.get("filenames"):
                continue
            relative = shipping_path(function["filenames"][0], root)
            if relative is None or (scope == "libraries" and relative.startswith("App/")):
                continue
            regions = function.get("regions", [])
            line = regions[0][0] if regions else None
            uncovered.append({"path": relative, "line": line, "symbol": function["name"]})
    if not files:
        raise ValueError("No shipping code in coverage export")
    expected = set()
    for base in ("Sources", "App"):
        if scope == "libraries" and base == "App":
            continue
        for path in (root / base).rglob("*.swift"):
            relative = shipping_path(str(path), root)
            if relative is not None:
                expected.add(relative)
    modules = []
    for module in sorted({row["module"] for row in files}):
        members = [row for row in files if row["module"] == module]
        modules.append({"module": module, "layer": members[0]["layer"], "files": len(members), **aggregate(members)})
    groups = {
        "engine_domain_including_platform_adapters": aggregate([row for row in files if row["layer"] <= 1]),
        "ui": aggregate([row for row in files if row["layer"] == 2]),
        "app_orchestration": aggregate([row for row in files if row["layer"] == 3]),
    }
    return {
        "schemaVersion": 1, "scope": scope, "metrics": aggregate(files), "groups": groups,
        "modules": modules, "files": sorted(files, key=lambda row: row["path"]),
        "unmapped_shipping_files": sorted(expected - seen),
        "uncovered_functions": sorted(uncovered, key=lambda row: (row["path"], row["line"] or 0, row["symbol"])),
        "limits": [
            "Execution coverage is not correctness or feature acceptance.",
            "Swift LLVM branch counts are not a reliable branch-completeness measure; review negative cases explicitly.",
            "Debug harnesses, tests, generated code and external dependencies are excluded from product totals.",
            "Unmapped shipping files are listed, not silently removed or reported as covered.",
            "Library tests do not measure App; the native workflow report measures App separately.",
        ],
    }


def demangle(report):
    entries = report["uncovered_functions"]
    if not entries:
        return
    result = subprocess.run(
        ["xcrun", "swift-demangle", "--compact"],
        input="\n".join(entry["symbol"] for entry in entries) + "\n",
        text=True, capture_output=True, check=True)
    names = result.stdout.splitlines()
    if len(names) != len(entries):
        raise ValueError("Incomplete demangler output")
    for entry, name in zip(entries, names):
        entry["name"] = name


def formatted(value):
    percent = percentage(value)
    return f"{percent:.1f}% ({value['covered']}/{value['count']})" if percent is not None else "n/a"


def markdown(report):
    lines = [f"# Coverage — {report['scope']}", "", "## Measured shipping code", "",
             "| Module | Lines | Functions | Regions |", "|---|---:|---:|---:|"]
    for row in report["modules"]:
        lines.append(f"| {row['module']} | {formatted(row['lines'])} | {formatted(row['functions'])} | {formatted(row['regions'])} |")
    lines.extend(["", "## Coverage boundaries", ""])
    lines.extend(f"- {limit}" for limit in report["limits"])
    lines.extend(["", "## Unmapped shipping files", ""])
    lines.extend(f"- `{path}`" for path in report["unmapped_shipping_files"])
    if not report["unmapped_shipping_files"]:
        lines.append("None in this scope.")
    lines.extend(["", "## Lowest-covered engine/domain files (includes live adapters)", "",
                  "| File | Lines |", "|---|---:|"])
    candidates = [row for row in report["files"] if row["layer"] <= 1 and row["lines"]["count"]]
    for row in sorted(candidates, key=lambda row: row["lines"]["percent"])[:25]:
        lines.append(f"| `{row['path']}` | {formatted(row['lines'])} |")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("input", type=pathlib.Path)
    parser.add_argument("--root", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1])
    parser.add_argument("--scope", choices=("libraries", "native-workflow"), required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    args = parser.parse_args()
    manifest = json.loads((args.root / "docs/architecture/imports.json").read_text())
    report = summarize(json.loads(args.input.read_text()), args.root, manifest, args.scope)
    demangle(report)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "summary.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    text = markdown(report)
    (args.output / "summary.md").write_text(text)
    print(text)


if __name__ == "__main__":
    main()
