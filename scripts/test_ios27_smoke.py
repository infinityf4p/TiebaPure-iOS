import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import ios27_smoke as ci


class SimulatorTests(unittest.TestCase):
    def test_selects_compatible_display_runtime(self):
        def runtime(identifier, model):
            return {"identifier": identifier, "isAvailable": True,
                    "supportedDeviceTypes": [{"identifier": model}]}

        duo = ci.RUNTIME + "-iPhone19-4"
        state = {"runtimes": [
            runtime(ci.RUNTIME, ci.PHONE), runtime(duo, ci.DUO),
            runtime(ci.RUNTIME + "0", ci.DUO),
        ]}
        self.assertEqual(ci.runtime_for(state, ci.PHONE), ci.RUNTIME)
        self.assertEqual(ci.runtime_for(state, ci.DUO), duo)
        state["runtimes"][1]["isAvailable"] = False
        with self.assertRaisesRegex(RuntimeError, "Duo runtime"):
            ci.runtime_for(state, ci.DUO)

    def test_failed_migration_is_discarded_before_tests(self):
        first = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        second = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        with tempfile.TemporaryDirectory() as home, patch.object(Path, "home", return_value=Path(home)), \
                patch.object(ci, "dispose") as dispose, patch.object(ci, "sim") as sim:
            sim.side_effect = [first, "Data Migration Failed", second, "Finished"]
            self.assertEqual(ci.new_device(ci.PHONE, ci.RUNTIME), second)
            dispose.assert_called_once_with(first)
            self.assertEqual([c.args[0] for c in sim.call_args_list],
                             ["create", "bootstatus", "create", "bootstatus"])

    def test_create_timeout_has_a_limit(self):
        with patch.object(ci, "sim", side_effect=subprocess.TimeoutExpired("create", 1)) as sim:
            with self.assertRaisesRegex(RuntimeError, "Unable to start"):
                ci.new_device(ci.PHONE, ci.RUNTIME)
            self.assertEqual(sim.call_count, 2)

    def test_requires_every_selected_test_to_actually_run(self):
        case = {"nodeType": "Test Case", "name": "testOpen()", "result": "Passed",
                "nodeIdentifier": "ReaderTests/testOpen()"}
        report = {"testNodes": [{"nodeType": "Test Plan", "children": [case]}]}
        selection = ["AppTests/ReaderTests", "AppTests/ReaderTests/testOpen"]
        ci.verify_cases(report, selection)
        with self.assertRaisesRegex(RuntimeError, "Missing test"):
            ci.verify_cases(report, ["AppTests/ReaderTests/testOpenDetail"])
        for result in ("Failed", "Skipped"):
            case["result"] = result
            with self.assertRaisesRegex(RuntimeError, "Not passed"):
                ci.verify_cases(report, selection)

    def test_manual_selection_uses_existing_fixtures(self):
        root = Path(__file__).resolve().parents[1]
        for selection in (ci.duo_cases(), ci.phone_cases()):
            self.assertEqual(len(selection), len(set(selection)))
            for name in selection:
                target, suite, *tests = name.split("/")
                source = (root / target / (suite + ".swift")).read_text()
                for test in tests:
                    self.assertIn("func " + test + "(", source)
                    self.assertNotIn("Live", test)
