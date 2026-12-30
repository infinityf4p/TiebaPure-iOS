import subprocess
import unittest
from pathlib import Path


class UISmokeTests(unittest.TestCase):
    def test_ui_retries_are_reported_without_hiding_output_or_failure(self):
        script = Path(__file__).with_name("ci-simulator.sh")
        command = r"""
            source "$1"
            xcodebuild() {
                printf '%s\n' "$1" \
                  "Test Case '-[TiebaPureUITests.Suite testOne]' started." \
                  "Test Case '-[TiebaPureUITests.Suite testTwo]' started (Iteration 2 of 2)." >&2
                return "$2"
            }
            ci_run_ui_tests "flag with spaces" "$2"
        """
        for status in (0, 65):
            run = subprocess.run(["bash", "-ec", command, "bash", script, str(status)],
                                 capture_output=True, text=True)
            self.assertEqual(run.returncode, status, run.stderr)
            self.assertIn("flag with spaces\n", run.stdout)
            self.assertIn("testOne]' started.", run.stdout)
            self.assertIn("testTwo]' started (Iteration 2 of 2).", run.stdout)
            self.assertEqual(run.stdout.count("::warning::"), 1)
            self.assertIn("::warning::XCTest is retrying testTwo\n", run.stdout)
