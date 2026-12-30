from contextlib import redirect_stdout
from io import StringIO
import json
import re
import struct
import zlib
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import ios27_smoke as ci


def fixture_png(width=1398, height=2034):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    pixels = (b"\0" + bytes(range(256)) * (width // 256) + b"\0" * (width % 256)) * height
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) +
            chunk(b"IDAT", zlib.compress(pixels, level=1)) + chunk(b"IEND", b""))


class SimulatorTests(unittest.TestCase):
    def test_only_candidates_on_the_affected_image_prefer_the_earlier_duo_runtime(self):
        earlier = "com.apple.CoreSimulator.SimRuntime.iOS-27-1"
        with patch.dict(ci.os.environ, {"DUO_RUNTIME": "auto"}, clear=True):
            self.assertEqual(ci.requested_runtime(ci.DUO), ci.RUNTIME)
            ci.os.environ["ImageVersion"] = "20261216.0451.1"
            with redirect_stdout(StringIO()) as output:
                self.assertEqual(ci.requested_runtime(ci.DUO), earlier)
            self.assertIn("27.1", output.getvalue())
            self.assertEqual(ci.requested_runtime(ci.PHONE), ci.RUNTIME)
            ci.os.environ["DUO_RUNTIME"] = "27.2"
            self.assertEqual(ci.requested_runtime(ci.DUO), ci.RUNTIME)
            ci.os.environ.update(ImageVersion="20261216.0451.2", DUO_RUNTIME="auto")
            self.assertEqual(ci.requested_runtime(ci.DUO), ci.RUNTIME)
            ci.os.environ["DUO_RUNTIME"] = "27.1"
            self.assertEqual(ci.requested_runtime(ci.DUO), earlier)
            self.assertEqual(ci.requested_runtime(ci.PHONE), ci.RUNTIME)
            ci.os.environ["DUO_RUNTIME"] = "unknown"
            with self.assertRaisesRegex(RuntimeError, "Unsupported simulator runtime"):
                ci.requested_runtime(ci.DUO)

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
        earlier = ci.RUNTIME.removesuffix("2") + "1"
        state["runtimes"].append(runtime(earlier, ci.DUO))
        self.assertEqual(ci.runtime_for(state, ci.DUO, earlier), earlier)
        state["runtimes"][1]["isAvailable"] = False
        with self.assertRaisesRegex(RuntimeError, "Duo runtime"):
            ci.runtime_for(state, ci.DUO)

    @patch.object(ci, "wait_for_host", return_value=None)
    def test_failed_migration_is_discarded_before_tests(self, wait):
        first = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        second = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
        with patch.object(ci, "dispose") as dispose, patch.object(ci, "sim") as sim:
            sim.side_effect = [first, "Data Migration Failed", second, "Finished"]
            self.assertEqual(ci.new_device(ci.PHONE, ci.RUNTIME), (second, None))
            dispose.assert_called_once_with(first)
            self.assertEqual([c.args[0] for c in sim.call_args_list],
                             ["create", "bootstatus"] * 2)
            wait.assert_called_once_with(seconds=120)

    def test_no_second_simulator_when_the_first_cannot_be_removed(self):
        with patch.object(ci, "dispose", return_value=False), patch.object(ci, "sim") as sim:
            sim.side_effect = ["AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", "Data Migration Failed"]
            with self.assertRaises(ci.SimulatorBootFailure):
                ci.new_device(ci.PHONE, ci.RUNTIME)
            self.assertEqual(sim.call_count, 2)

    def test_duo_path_is_resolved_before_boot_for_the_targeted_device(self):
        device = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        devices = {ci.RUNTIME: [{"udid": device, "dataPath": "/a/b/data"}]}
        with patch.object(ci, "sim") as sim, patch.object(ci, "wait_for_host"), \
                patch.object(ci.DuoDriver, "wait_for_display") as ready:
            sim.side_effect = [device, ci.json.dumps({"devices": devices}), "Device already booted, nothing to do."]
            selected, driver = ci.new_device(ci.DUO, ci.RUNTIME, "controller")
            self.assertEqual(selected, device)
            self.assertEqual(driver.apps, Path("/a/b/data/Containers/Data/Application"))
            self.assertEqual(sim.call_args_list[1].args, ("list", "devices", device, "-j"))
            self.assertEqual(sim.call_args_list[2].args, ("bootstatus", device, "-b"))
            ready.assert_called_once_with()

    def test_duo_progress_window_incident_still_checks_launch_and_display(self):
        device = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        devices = {ci.RUNTIME: [{"udid": device, "dataPath": "/fixture/data"}]}
        incident = "Reporting migration failure due to migration progress window incident"
        with patch.object(ci, "sim") as sim, patch.object(ci, "wait_for_host"), \
                patch.object(ci.DuoDriver, "wait_for_display") as ready, redirect_stdout(StringIO()) as log:
            sim.side_effect = [device, json.dumps({"devices": devices}), "Data Migration Failed",
                               "data migration: " + incident, "com.apple.Preferences: 314", ""]
            selected, driver = ci.new_device(ci.DUO, ci.RUNTIME, "controller")
            self.assertEqual(selected, device)
            self.assertEqual(driver.device, device)
            self.assertEqual(sim.call_args_list[3].args[:4], ("spawn", device, "log", "show"))
            self.assertEqual(sim.call_args_list[4].args, ("launch", device, "com.apple.Preferences"))
            self.assertEqual(sim.call_args_list[5].args, ("terminate", device, "com.apple.Preferences"))
            ready.assert_called_once_with()
            self.assertIn("::warning::", log.getvalue())

    def test_missing_or_mixed_migration_reports_do_not_start_tests(self):
        incident = "Reporting migration failure due to migration progress window incident"
        for report in ("", "Reporting migration failure due to invalid data",
                       incident + "\nReporting migration failure due to invalid data"):
            with self.subTest(report=report), patch.object(ci, "sim", return_value=report) as sim:
                self.assertFalse(ci.duo_progress_window_incident("fixture"))
                sim.assert_called_once()

    def test_unresponsive_duo_is_disposed_before_xctest(self):
        device = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        devices = {ci.RUNTIME: [{"udid": device, "dataPath": "/fixture/data"}]}
        incident = "Reporting migration failure due to migration progress window incident"
        for launch in ("", "com.apple.Preferences: 0", subprocess.TimeoutExpired(["launch"], 60)):
            with self.subTest(launch=launch), patch.object(ci, "sim") as sim, \
                    patch.object(ci, "dispose", return_value=False) as dispose, \
                    patch.object(ci.DuoDriver, "wait_for_display") as ready:
                sim.side_effect = [device, json.dumps({"devices": devices}),
                                   "Data Migration Failed", incident, launch]
                with self.assertRaises(ci.SimulatorBootFailure):
                    ci.new_device(ci.DUO, ci.RUNTIME, "controller")
                dispose.assert_called_once_with(device)
                ready.assert_not_called()

    def test_failed_initial_screen_is_removed_before_the_second_boot(self):
        first = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
        second = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"

        def boot(device):
            group = {ci.RUNTIME: [{"udid": device, "dataPath": "/fixture/" + device}]}
            return [device, ci.json.dumps({"devices": group}), "Finished"]

        with patch.object(ci, "sim") as sim, patch.object(ci, "wait_for_host"), \
                patch.object(ci, "dispose", return_value=True) as dispose, \
                patch.object(ci.DuoDriver, "wait_for_display") as ready:
            sim.side_effect = boot(first) + boot(second)
            ready.side_effect = [ci.SimulatorBootFailure("No display"), None]
            selected, driver = ci.new_device(ci.DUO, ci.RUNTIME, "controller")
            self.assertEqual((selected, driver.device), (second, second))
            dispose.assert_called_once_with(first)
            sim.side_effect = boot(first)
            ready.side_effect = RuntimeError("Different simulator")
            with self.assertRaisesRegex(RuntimeError, "Different simulator"):
                ci.new_device(ci.DUO, ci.RUNTIME, "controller")
            self.assertEqual(dispose.call_count, 2)

    def test_boot_wait_is_bounded_and_skipped_for_idle_machines(self):
        with patch.object(ci.os, "cpu_count", return_value=3), patch.object(ci.time, "sleep") as sleep, \
                patch.object(ci.time, "monotonic", side_effect=[0, 0, 0, 20]), \
                patch.object(ci.os, "getloadavg", side_effect=[(1,), (98,), (61,)]):
            ci.wait_for_host()
            sleep.assert_not_called()
            ci.wait_for_host(20)
            sleep.assert_called_once_with(20)

    def test_only_display_startup_problems_trigger_handoff(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        with patch.object(driver, "control") as control:
            state = {"udid": "fixture", "activeScreen": "cover", "orientation": "portrait", "hingeAngle": 0}
            control.return_value = state
            driver.wait_for_display()
            control.assert_called_once_with("state", timeout=210)
            control.return_value = dict(state, udid="other")
            with self.assertRaisesRegex(RuntimeError, "different simulator"):
                driver.wait_for_display()
            control.return_value = dict(state, activeScreen="inner", hingeAngle=180)
            with patch.object(driver, "move", side_effect=subprocess.TimeoutExpired("close", 115)):
                with self.assertRaises(ci.SimulatorBootFailure):
                    driver.wait_for_display()
            for exc in (subprocess.TimeoutExpired("state", 1),
                        subprocess.CalledProcessError(1, "state", stderr="no display is active")):
                control.side_effect = exc
                with self.assertRaises(ci.SimulatorBootFailure):
                    driver.wait_for_display()
            control.side_effect = subprocess.CalledProcessError(
                1, "state", stderr="The specified device was not found. (Name: fixture)"
            )
            with self.assertRaisesRegex(ci.SimulatorBootFailure, "CoreDevice lost"):
                driver.wait_for_display()
            control.side_effect = subprocess.CalledProcessError(1, "state", stderr="controller failed")
            with self.assertRaises(subprocess.CalledProcessError):
                driver.wait_for_display()

    def test_hinge_and_rotation_validate_both_display_and_orientation(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        tall = dict(udid="fixture", orientation="portrait", activeScreen="inner", hingeAngle=180)
        wide = dict(tall, orientation="landscape")
        with patch.object(driver, "control", return_value=tall) as control:
            self.assertEqual(driver.move("tall"), tall)
            control.assert_called_once_with("open")
        with patch.object(driver, "control", side_effect=[tall, wide]) as control:
            self.assertEqual(driver.move("wide"), wide)
            self.assertEqual([c.args for c in control.call_args_list], [("open",), ("rotate", "landscape")])
        with patch.object(driver, "control", return_value=tall):
            with self.assertRaisesRegex(RuntimeError, "Wrong display"):
                driver.move("cover")
            with self.assertRaisesRegex(RuntimeError, "Wrong orientation"):
                driver.move("wide")

    def test_timeout_checks_the_actual_hinge_before_another_movement(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        closed = dict(udid="fixture", activeScreen="cover", orientation="portrait", hingeAngle=0)
        opened = dict(closed, activeScreen="inner", hingeAngle=180)
        timeout = subprocess.TimeoutExpired("close", 115)
        with patch.object(driver, "control") as control:
            control.side_effect = [timeout, closed]
            self.assertEqual(driver.move("cover"), closed)
            self.assertEqual([c.args for c in control.call_args_list], [("close",), ("state",)])
            control.reset_mock()
            control.side_effect = [timeout, opened, closed]
            self.assertEqual(driver.move("cover"), closed)
            self.assertEqual([c.args for c in control.call_args_list], [("close",), ("state",), ("close",)])
            control.side_effect = [timeout, dict(closed, udid="other")]
            with self.assertRaisesRegex(RuntimeError, "different simulator"):
                driver.move("cover")
            control.side_effect = [timeout, opened, dict(closed, hingeAngle=160)]
            with self.assertRaisesRegex(RuntimeError, "hinge angle"):
                driver.move("cover")
            control.side_effect = [timeout, opened, timeout]
            with self.assertRaises(subprocess.TimeoutExpired):
                driver.move("cover")
            control.side_effect = [dict(opened, hingeAngle=92.3)]
            self.assertEqual(driver.move("half")["hingeAngle"], 92.3)
            control.side_effect = [opened]
            with self.assertRaisesRegex(RuntimeError, "hinge angle"):
                driver.move("half")

    def test_missing_display_retries_share_one_controller_deadline(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        unavailable = subprocess.CalledProcessError(1, "state", stderr="no display is active")
        with patch.object(ci, "read", side_effect=[unavailable, unavailable]) as read, \
                patch.object(ci.time, "monotonic", side_effect=[0, 0, 7, 8, 9.5, 10]), \
                patch.object(ci.time, "sleep") as sleep:
            with self.assertRaises(subprocess.TimeoutExpired):
                driver.control("state", timeout=10)
            self.assertEqual([c.kwargs["timeout"] for c in read.call_args_list], [10, 2])
            self.assertEqual([c.args for c in sleep.call_args_list], [(1,), (0.5,)])

    def test_movie_rotates_the_open_screen_without_replaying_the_hinge(self):
        with tempfile.TemporaryDirectory() as folder:
            driver = ci.DuoDriver("fixture", "cli", Path(folder))
            cover = dict(udid="fixture", activeScreen="cover", orientation="portrait",
                         hingeAngle=0, displayId=1, sizePoints=[466, 678])
            wide = dict(cover, activeScreen="inner", orientation="landscape",
                        hingeAngle=180, displayId=2, sizePoints=[951, 669])
            tall = dict(wide, orientation="portrait", sizePoints=[669, 951])
            with patch.object(ci, "RESULTS", Path(folder)), patch.object(ci, "mark_output"), \
                    patch.object(driver, "control", side_effect=[cover, wide, tall, cover]) as control, \
                    patch.object(driver, "capture") as capture, patch.object(ci.time, "sleep"):
                driver.snapshot("prepareCover", "prepare")
                driver.snapshot("cover", "movie-cover")
                driver.snapshot("wide", "movie-wide")
                driver.snapshot("tall", "movie-tall")
                driver.snapshot("cover", "movie-return")
                self.assertEqual([c.args for c in control.call_args_list],
                                 [("close",), ("open",), ("rotate", "portrait"), ("close",)])
                self.assertEqual([c.args[0] for c in capture.call_args_list], [cover, wide, tall, cover])
                self.assertIsNone(driver.prepared_cover)

    def test_reusing_a_display_never_skips_a_required_hinge_change(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        closed = dict(udid="fixture", activeScreen="cover", orientation="portrait", hingeAngle=0)
        opened = dict(closed, activeScreen="inner", orientation="landscape", hingeAngle=180)
        half = dict(opened, hingeAngle=90)
        with patch.object(driver, "control", return_value=opened) as control:
            self.assertEqual(driver.move("wide", half), opened)
            control.assert_called_once_with("open")
            control.reset_mock()
            control.side_effect = [opened, closed, opened, closed]
            self.assertEqual(driver.move("cycle", opened), closed)
            self.assertEqual([c.args for c in control.call_args_list],
                             [("open",), ("close",), ("open",), ("close",)])
            control.side_effect = [half, dict(opened, udid="another")]
            with self.assertRaisesRegex(RuntimeError, "hinge angle"):
                driver.move("wide", dict(opened, orientation="portrait"))
            with self.assertRaisesRegex(RuntimeError, "different simulator"):
                driver.move("wide", dict(opened, orientation="portrait"))

    def test_only_an_unsettled_sensor_gets_another_rotation(self):
        driver = ci.DuoDriver("fixture", "cli", Path("."))
        initial = dict(udid="fixture", activeScreen="cover", orientation="landscape", hingeAngle=0)
        expected = dict(initial, orientation="portrait", sizePoints=[466, 678])
        lag = subprocess.CalledProcessError(
            1, "rotate", stderr="duoctl: the active screen did not rotate to portrait (the app may not support it)"
        )
        with patch.object(driver, "control") as control, patch.object(ci.time, "sleep"), patch.object(ci, "sim") as sim:
            control.side_effect = [initial, lag, expected]
            self.assertEqual(driver.snapshot("prepareCover", "resolution-start"), "ok 466 678")
            self.assertEqual([c.args for c in control.call_args_list],
                             [("close",), ("rotate", "portrait"), ("rotate", "portrait")])
            self.assertFalse(driver.records)
            sim.assert_not_called()
            control.side_effect = [initial, lag, lag]
            with self.assertRaises(subprocess.CalledProcessError):
                driver.move("cover")
            control.side_effect = [initial, subprocess.CalledProcessError(1, "rotate", stderr="other")]
            with self.assertRaises(subprocess.CalledProcessError):
                driver.move("cover")

    @patch.object(ci, "wait_for_host", return_value=None)
    def test_create_timeout_has_a_limit(self, _wait):
        with patch.object(ci, "sim", side_effect=subprocess.TimeoutExpired("create", 1)) as sim:
            with self.assertRaisesRegex(RuntimeError, "Unable to start"):
                ci.new_device(ci.PHONE, ci.RUNTIME)
            self.assertEqual(sim.call_count, 2)

    def test_upload_is_requested_only_after_the_first_complete_capture(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            root = Path(tmp)
            output = root / "outputs"
            driver = ci.DuoDriver("device", "controller", root)
            state = {"hingeAngle": 0, "activeScreen": "cover", "sizePoints": [466, 678],
                     "orientation": "portrait", "displayId": 1}
            with patch.dict(ci.os.environ, {"GITHUB_OUTPUT": str(output)}), \
                    patch.object(ci, "RESULTS", root), patch.object(driver, "move", return_value=state), \
                    patch.object(ci.time, "sleep"), patch.object(ci, "sim") as capture:
                driver.snapshot("prepareCover", "prepare")
                capture.assert_not_called()
                capture.side_effect = lambda *args, **kwargs: args[-1].write_bytes(b"")
                with self.assertRaisesRegex(RuntimeError, "blank screenshot"):
                    driver.snapshot("cover", "blank")
                self.assertFalse(output.exists())

                png = fixture_png()
                capture.side_effect = lambda *args, **kwargs: args[-1].write_bytes(png[:-1])
                with self.assertRaisesRegex(RuntimeError, "Incomplete screenshot"):
                    driver.snapshot("cover", "partial")
                capture.side_effect = lambda *args, **kwargs: args[-1].write_bytes(fixture_png(2034, 1398))
                with self.assertRaisesRegex(RuntimeError, "dimensions"):
                    driver.snapshot("cover", "rotated")
                self.assertFalse(output.exists())
                self.assertFalse(list(root.iterdir()))
                capture.side_effect = lambda *args, **kwargs: args[-1].write_bytes(png)
                for name in ("reader-cover", "reader-return"):
                    self.assertEqual(driver.snapshot("cover", name), "ok 466 678")
                    self.assertIn(name, (root / "poses.json").read_text())
                    self.assertEqual(output.read_text(), "has-fixtures=true\n")

    def test_stationary_frames_reuse_only_the_display_and_still_validate_each_png(self):
        with tempfile.TemporaryDirectory() as folder, redirect_stdout(StringIO()):
            root = Path(folder)
            driver = ci.DuoDriver("fixture", "cli", root)
            cover = dict(udid="fixture", displayId=1, activeScreen="cover", orientation="portrait",
                         hingeAngle=0, sizePoints=[466, 678])
            with patch.object(ci, "RESULTS", root), patch.object(ci, "mark_output"), \
                    patch.object(driver, "move", return_value=cover) as move, \
                    patch.object(ci.time, "sleep"), patch.object(ci, "sim") as capture:
                png = fixture_png()
                capture.side_effect = lambda *args, **kwargs: args[-1].write_bytes(png)
                driver.snapshot("cover", "start")
                driver.snapshot("stay", "scrolled")
                driver.snapshot("stay", "returned")
                move.assert_called_once_with("cover")
                self.assertEqual(capture.call_count, 3)
                self.assertEqual(driver.records[-1]["sameDisplayAs"], "scrolled")

                png = fixture_png(2034, 1398)
                with self.assertRaisesRegex(RuntimeError, "dimensions"):
                    driver.snapshot("stay", "rotated")
                self.assertFalse((root / "rotated.png").exists())
                self.assertIsNone(driver.last_display)
                png = fixture_png()
                driver.snapshot("stay", "rechecked")
                driver.snapshot("prepareCover", "next-test")
                driver.snapshot("stay", "next-frame")
                self.assertEqual([c.args[0] for c in move.call_args_list],
                                 ["cover", "stay", "cover", "stay"])
                self.assertNotIn("sameDisplayAs", driver.records[-1])

    def test_only_timed_out_capture_is_retried_on_the_same_display(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            root = Path(tmp)
            device = ci.DuoDriver("fixture", "cli", root)
            state = dict(udid="fixture", hingeAngle=0, activeScreen="cover", sizePoints=[466, 678],
                         orientation="portrait", displayId=1)
            png = fixture_png()
            paths = []

            def timeout_then_capture(*args, **kwargs):
                paths.append(args[-1])
                if len(paths) == 1:
                    args[-1].write_bytes(png[:-1])
                    raise subprocess.TimeoutExpired("simctl", 90)
                args[-1].write_bytes(png)

            with patch.object(ci, "RESULTS", root), patch.object(ci, "mark_output") as mark, \
                    patch.object(device, "move", return_value=state) as move, \
                    patch.object(device, "control", return_value=state) as control, \
                    patch.object(ci.time, "sleep"), patch.object(ci, "sim", side_effect=timeout_then_capture) as take:
                self.assertEqual(device.snapshot("cover", "fixture-cover"), "ok 466 678")
                move.assert_called_once_with("cover")
                control.assert_called_once_with("state", timeout=90)
                self.assertEqual(take.call_count, 2)
                self.assertNotEqual(paths[0], paths[1])
                self.assertFalse(any(p.exists() for p in paths))
                self.assertEqual((root / "fixture-cover.png").read_bytes(), png)
                self.assertEqual(len(device.records), 1)
                mark.assert_called_once_with("has-fixtures")

    def test_screenshot_failure_never_replays_a_pose_or_produces_a_false_success(self):
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(StringIO()):
            root = Path(tmp)
            device = ci.DuoDriver("fixture", "cli", root)
            state = dict(udid="fixture", hingeAngle=0, activeScreen="cover", sizePoints=[466, 678],
                         orientation="portrait", displayId=1)
            with patch.object(ci, "RESULTS", root), patch.object(ci.time, "monotonic", return_value=100), \
                    patch.object(device, "control") as control, patch.object(ci, "sim") as take:
                take.side_effect = subprocess.TimeoutExpired("simctl", 90)
                control.return_value = dict(state, displayId=2)
                with self.assertRaisesRegex(RuntimeError, "display changed"):
                    device.capture(state, "changed", 270)
                self.assertEqual(take.call_count, 1)
                control.return_value = state
                with self.assertRaises(subprocess.TimeoutExpired):
                    device.capture(state, "hung", 160)
                self.assertEqual(take.call_count, 3)
                self.assertEqual(take.call_args.kwargs["timeout"], 60)
                self.assertEqual(control.call_args.kwargs["timeout"], 40)
                with self.assertRaises(subprocess.TimeoutExpired):
                    device.capture(state, "budget", 120)
                self.assertEqual(take.call_count, 4)
                self.assertEqual(take.call_args.kwargs["timeout"], 20)
                with self.assertRaisesRegex(RuntimeError, "did not settle"):
                    device.capture(state, "late", 95)
                self.assertEqual(take.call_count, 4)
                take.side_effect = subprocess.CalledProcessError(1, "simctl")
                with self.assertRaises(subprocess.CalledProcessError):
                    device.capture(state, "error", 270)
                self.assertEqual(take.call_count, 5)
                self.assertFalse(list(root.iterdir()))
                self.assertFalse(device.records)

    def test_only_an_unstarted_suite_can_move_to_a_new_host_once(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ci, "exercise") as exercise:
            output = Path(tmp) / "outputs"
            report = Path(tmp) / "report"
            with patch.dict(ci.os.environ, {"ALLOW_DUO_HANDOFF": "1", "GITHUB_OUTPUT": str(output),
                                            "GITHUB_STEP_SUMMARY": str(report)}):
                exercise.side_effect = RuntimeError("Failed test")
                with self.assertRaisesRegex(RuntimeError, "Failed test"):
                    ci.run_checks(ci.DUO, ci.RUNTIME, Path(tmp))
                self.assertFalse(output.exists())
                self.assertNotIn("全部通过", report.read_text())

                exercise.side_effect = ci.SimulatorBootFailure("Data Migration Failed")
                with self.assertRaises(ci.SimulatorBootFailure):
                    ci.run_checks(ci.PHONE, ci.RUNTIME, Path(tmp))
                with redirect_stdout(StringIO()):
                    ci.run_checks(ci.DUO, ci.RUNTIME, Path(tmp))
                self.assertEqual(output.read_text(), "needs-fresh-host=true\n")
                self.assertIn("duo-fresh-host", report.read_text())
                ci.os.environ.pop("ALLOW_DUO_HANDOFF")
                with self.assertRaises(ci.SimulatorBootFailure):
                    ci.run_checks(ci.DUO, ci.RUNTIME, Path(tmp))

    def test_reports_verified_results_for_the_actual_runtime(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ci, "exercise") as exercise:
            report = Path(tmp) / "report"
            with patch.dict(ci.os.environ, {"GITHUB_STEP_SUMMARY": str(report)}):
                exercise.return_value = (17, 60)
                ci.run_checks(ci.DUO, ci.RUNTIME + "-iPhone19-4", Path(tmp))
                exercise.return_value = (26, 0)
                ci.run_checks(ci.PHONE, ci.RUNTIME, Path(tmp))
                result = report.read_text()
                self.assertIn("iPhone Duo · iOS 27.2", result)
                self.assertIn("17 项测试全部通过", result)
                self.assertIn("60 张截图", result)
                self.assertIn("26 项测试全部通过", result)
                self.assertEqual(result.count("duo-fixtures"), 1)

    def test_failure_summary_names_only_unpassed_tests_and_preserves_original_error(self):
        report = {"testNodes": [{"nodeType": "Test Plan", "children": [
            {"nodeType": "Test Case", "result": "Passed", "name": "testDone()"},
            {"nodeType": "Test Case", "result": "Failed", "name": "testEdit()", "message": "private"},
            {"nodeType": "Test Case", "result": "Skipped", "name": "testNotRun"},
            {"nodeType": "Test Failure", "name": "testDetails()"},
        ]}]}
        with tempfile.TemporaryDirectory() as tmp, patch.object(ci, "exercise") as exercise, \
                patch.object(ci, "read") as read:
            folder = Path(tmp)
            out = folder / "summary"
            (folder / "Test-1.xcresult").mkdir()
            (folder / "Test-2.xcresult").mkdir()
            exercise.side_effect = RuntimeError("fixture failure")
            read.side_effect = [json.dumps(report), "truncated", subprocess.TimeoutExpired("xcrun", 30)]
            with patch.dict(ci.os.environ, {"GITHUB_STEP_SUMMARY": str(out)}):
                for _ in range(3):
                    with self.assertRaisesRegex(RuntimeError, "fixture failure"):
                        ci.run_checks(ci.PHONE, ci.RUNTIME, folder)
            self.assertEqual(read.call_args.args[-1], folder / "Test-2.xcresult")
            summary = out.read_text()
            self.assertEqual(summary.count("检查未通过"), 3)
            self.assertEqual(summary.count("testEdit()"), 1)
            self.assertIn("testNotRun", summary)
            for text in ("testDone", "private", "testDetails"):
                self.assertNotIn(text, summary)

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

    def test_duo_runs_each_case_once_and_leaves_reverse_landscape_until_last(self):
        batches = ci.duo_batches()
        self.assertEqual(len(batches), 3)
        timed = {case.split("/")[-1] for case in batches[0]}
        self.assertEqual(timed, {
            "testDuoMovieKeepsPauseAndCloseAvailable",
            "testForegroundBackgroundKeepsFixtureContent",
            "testForegroundKeepsTheHotCategoryUntilManualRefresh",
        })
        self.assertEqual([c.split("/")[-1] for c in batches[-1]], ["testDuoExpandedHomeClosesThenRefreshes"])

    def test_each_batch_has_its_own_result_and_a_failure_stops_the_plan(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(ci.os.environ, {"RUNNER_TEMP": "tmp"}), \
                patch.object(ci, "fetch_controller"), patch.object(ci, "wait_for_host"), \
                patch.object(ci.subprocess, "run"), patch.object(ci, "read", return_value="{}"), \
                patch.object(ci, "new_device") as create, patch.object(ci, "dispose") as dispose, \
                patch.object(ci, "verify_cases") as verify, redirect_stdout(StringIO()):
            folder = Path(tmp)
            (folder / "TiebaPure.xctestrun").touch()
            driver = Mock(records=[])
            create.return_value = ("one", driver)
            verify.side_effect = lambda report, cases: len(cases)
            batches = ci.duo_batches()
            count, _ = ci.exercise(ci.DUO, ci.RUNTIME, folder)
            self.assertEqual(count, sum(map(len, batches)))
            create.assert_called_once()
            dispose.assert_called_once_with("one")
            driver.verify_captures.assert_called_once()
            calls = driver.run.call_args_list
            self.assertEqual(len(calls), len(batches))
            self.assertEqual(len({call.args[1] for call in calls}), 1)
            for i, (call, batch) in enumerate(zip(calls, batches), 1):
                cmd = call.args[0]
                self.assertIn("platform=iOS Simulator,id=one", cmd)
                self.assertIn(str(folder / f"Test-{i}.xcresult"), cmd)
                self.assertEqual([s.split(":", 1)[1] for s in cmd if s.startswith("-only-testing:")], batch)
            driver.reset_mock()
            verify.side_effect = [len(batches[0]), RuntimeError("Missing test")]
            with self.assertRaisesRegex(RuntimeError, "Missing test"):
                ci.exercise(ci.DUO, ci.RUNTIME, folder)
            self.assertEqual(driver.run.call_count, 2)
            driver.verify_captures.assert_not_called()
            self.assertEqual(dispose.call_count, 2)

    def test_phone_batches_keep_all_selectors_and_share_one_timeout(self):
        batches = ci.phone_batches()
        self.assertGreater(len(batches), 1)
        self.assertEqual([case for batch in batches for case in batch], ci.phone_cases())
        with tempfile.TemporaryDirectory() as tmp, patch.dict(ci.os.environ, {"RUNNER_TEMP": "tmp"}), \
                patch.object(ci, "wait_for_host"), patch.object(ci.subprocess, "run") as run, \
                patch.object(ci, "read", return_value="{}"), patch.object(ci, "verify_cases", return_value=1), \
                patch.object(ci, "new_device", return_value=("one", None)), patch.object(ci, "dispose") as dispose, \
                patch.object(ci.time, "monotonic", side_effect=[100, 105, 2801]), redirect_stdout(StringIO()):
            folder = Path(tmp)
            (folder / "TiebaPure.xctestrun").touch()
            with self.assertRaisesRegex(RuntimeError, "iPhone test plan timed out"):
                ci.exercise(ci.PHONE, ci.RUNTIME, folder)
            calls = [call for call in run.call_args_list if call.args[0][0] == "xcodebuild"]
            self.assertEqual(len(calls), 1)
            self.assertEqual(calls[0].kwargs["timeout"], 2695)
            self.assertTrue(calls[0].kwargs["check"])
            dispose.assert_called_once_with("one")

    def test_scenarios_requiring_the_duo_driver_are_included(self):
        # A normal phone skips Duo-only tests, so missing a selector here
        # would leave the scenario untested on both devices.
        root = Path(__file__).resolve().parents[1]
        source = (root / "TiebaPureUITests" / "TiebaPureUITests.swift").read_text()
        declared = set(re.findall(r"func (testDuo\w+)\(", source))
        selected = {case.split("/")[-1] for batch in ci.duo_batches() for case in batch}
        self.assertTrue(declared)
        self.assertEqual(declared - selected, set())

    def test_standard_and_manual_selections_use_existing_fixtures(self):
        # xcodebuild can succeed even when a renamed -only-testing selector
        # silently matches nothing. Check both CI paths before booting a device.
        root = Path(__file__).resolve().parents[1]
        workflow = (root / ".github/workflows/ci.yml").read_text()
        standard = re.findall(r"-only-testing:(TiebaPureUITests/\w+/\w+)", workflow)
        self.assertTrue(standard)
        duo = [case for batch in ci.duo_batches() for case in batch]
        for selection in (standard, duo, ci.phone_cases()):
            self.assertEqual(len(selection), len(set(selection)))
            for name in selection:
                target, suite, *tests = name.split("/")
                source = (root / target / (suite + ".swift")).read_text()
                for test in tests:
                    self.assertIn("func " + test + "(", source)
                    self.assertNotIn("Live", test)
