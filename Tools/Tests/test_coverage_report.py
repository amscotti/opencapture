import copy
import importlib.util
import pathlib
import tempfile
import unittest


MODULE_PATH = pathlib.Path(__file__).resolve().parents[1] / "coverage_report.py"
SPEC = importlib.util.spec_from_file_location("coverage_report", MODULE_PATH)
REPORTER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(REPORTER)


def entry(path, covered=2, count=4):
    return {"filename": str(path), "summary": {
        metric: {"count": count, "covered": covered} for metric in REPORTER.METRICS}}


class CoverageReportTests(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory()
        self.addCleanup(self.workspace.cleanup)
        self.root = pathlib.Path(self.workspace.name)
        self.manifest = {"targets": {"OCCore": {"layer": 0}, "App": {"layer": 3}}}
        for path in ("Sources/OCCore/Geometry.swift", "Sources/OCCore/Untested.swift", "App/SessionController.swift",
                     "App/WorkflowSmoke.swift", "App/CaptureSmoke.swift", "Tests/Fixture.swift",
                     "Sources/OCUIEditor/EditorLayoutProbe.swift"):
            full = self.root / path
            full.parent.mkdir(parents=True, exist_ok=True)
            full.write_text("fixture\n")
        self.payload = {"type": "llvm.coverage.json.export", "version": "3.0.1", "data": [{"files": [
            entry(self.root / "Sources/OCCore/Geometry.swift"),
            entry(self.root / "App/SessionController.swift", covered=0),
            entry(self.root / "App/WorkflowSmoke.swift", covered=4),
            entry(self.root / "App/CaptureSmoke.swift", covered=4),
            entry(self.root / "Sources/OCUIEditor/EditorLayoutProbe.swift", covered=4),
            entry(self.root / "Tests/Fixture.swift", covered=4),
            entry(self.root / "build/Generated.swift", covered=4),
        ], "functions": []}]}

    def test_shipping_totals_exclude_harness_tests_and_generated_code(self):
        report = REPORTER.summarize(self.payload, self.root, self.manifest, "native-workflow")
        self.assertEqual(report["metrics"]["lines"], {"count": 8, "covered": 2, "percent": 25.0})
        self.assertEqual([row["module"] for row in report["modules"]], ["App", "OCCore"])
        self.assertEqual(report["groups"]["app_orchestration"]["lines"]["covered"], 0)

    def test_unmapped_product_logic_remains_visible(self):
        report = REPORTER.summarize(self.payload, self.root, self.manifest, "libraries")
        self.assertEqual(report["unmapped_shipping_files"], ["Sources/OCCore/Untested.swift"])
        self.assertNotIn("App", [row["module"] for row in report["modules"]])

    def test_invalid_or_impossible_counts_are_not_accepted(self):
        for bad in (-1, 5, True, "4"):
            payload = copy.deepcopy(self.payload)
            payload["data"][0]["files"][0]["summary"]["lines"]["covered"] = bad
            with self.assertRaises(ValueError):
                REPORTER.summarize(payload, self.root, self.manifest, "libraries")

    def test_unknown_schema_and_empty_exports_fail(self):
        for version, data in (("99.0.0", self.payload["data"]), ("3.0.1", [])):
            payload = {"type": "llvm.coverage.json.export", "version": version, "data": data}
            with self.assertRaises(ValueError):
                REPORTER.summarize(payload, self.root, self.manifest, "libraries")

    def test_duplicate_mappings_do_not_double_count(self):
        payload = copy.deepcopy(self.payload)
        payload["data"][0]["files"].append(payload["data"][0]["files"][0])
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            REPORTER.summarize(payload, self.root, self.manifest, "libraries")

    def test_unexecuted_code_is_not_removed_from_the_denominator(self):
        payload = copy.deepcopy(self.payload)
        payload["data"][0]["files"].append(entry(self.root / "Sources/OCCore/Untested.swift", covered=0, count=20))
        report = REPORTER.summarize(payload, self.root, self.manifest, "libraries")
        self.assertEqual(report["metrics"]["lines"]["count"], 24)
        self.assertEqual(report["metrics"]["lines"]["covered"], 2)
        self.assertFalse(report["unmapped_shipping_files"])


if __name__ == "__main__":
    unittest.main()
