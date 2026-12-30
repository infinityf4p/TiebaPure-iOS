"""Run iOS 27 regression checks on a disposable GitHub runner with synthetic fixtures."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import time

RESULTS = Path("artifacts/duo")
DUO = "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
PHONE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"
# Simulator input only. This is never built into any app or test target.
DUOCTL = "c6ff3e961a9858fb061907448e702d7d1617dc4a"
HASHES = {
    "duoctl": "2cac62ae4de41403e94ed879d086e8e2bce4a0722fdef2b70ee51361be0368db",
    "duoctl-helper.m": "be2c6dc803d8488d338fdc8e7930b8a2dfe0d8e25685139b5069a4ca7c1bd6c9",
}


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def mark_output(name):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print(f"{name}=true", file=output)


def read(*command, timeout=90, **kwargs):
    return subprocess.check_output(command, text=True, timeout=timeout, **kwargs).strip()


def sim(*args, **kwargs):
    return read("xcrun", "simctl", *args, **kwargs)


def fetch_controller(folder):
    for filename, expected in HASHES.items():
        path = folder / filename
        url = f"https://raw.githubusercontent.com/skarol/duoctl/{DUOCTL}/skills/duoctl/scripts/{filename}"
        read("curl", "-q", "--proto", "=https", "--fail", "--silent", "--show-error",
             "--retry", "3", "--max-time", "35", "--output", path, url, timeout=160)
        require(hashlib.sha256(path.read_bytes()).hexdigest() == expected, filename + " digest mismatch")
    return folder / "duoctl"


class DuoDriver:
    """Receive pose requests from the UI test runner of this new simulator."""
    def __init__(self, device, controller, data):
        self.device = device
        self.controller = controller
        self.apps = data / "Containers/Data/Application"
        self.records = []
        self.last_display = None
        self.prepared_cover = None

    def wait_for_display(self):
        # bootstatus can finish before CoreSimulator and the display service
        # answer requests. Only startup can transfer to another runner.
        try:
            state = self.control("state", timeout=210)
            require(state.get("udid") == self.device, "Controller returned a different simulator")
            if (state["activeScreen"], state["orientation"], state["hingeAngle"]) != ("cover", "portrait", 0):
                self.move("cover")
        except subprocess.TimeoutExpired as exc:
            raise SimulatorBootFailure("Duo display service did not respond") from exc
        except subprocess.CalledProcessError as exc:
            message = exc.stderr or ""
            if "no display is active" in message:
                raise SimulatorBootFailure("No active Duo screen after boot") from exc
            if "The specified device was not found" in message and self.device in message:
                raise SimulatorBootFailure("CoreDevice lost this Duo during boot") from exc
            raise

    def control(self, *args, timeout=115):
        # During a hinge hand-off CoreSimulator briefly has no active screen.
        # Only retry this specific transient state, never an assertion or a tap.
        deadline = time.monotonic() + timeout
        for attempt in range(3):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise subprocess.TimeoutExpired(args, timeout)
            try:
                response = read(sys.executable, self.controller, "-d", self.device,
                                *map(str, args), stderr=subprocess.PIPE, timeout=remaining)
                return json.loads(response)
            except subprocess.CalledProcessError as exc:
                print("Duo driver:", exc.stderr.strip(), file=sys.stderr)
                if attempt == 2 or "no display is active" not in exc.stderr:
                    raise
                time.sleep(min(1 + attempt, max(0, deadline - time.monotonic())))

    def hinge_matches(self, state, action):
        require(state.get("udid") == self.device, "Hinge reported a different simulator")
        angle = state.get("hingeAngle")
        if angle is None:
            return False
        if action == "half":
            return 45 <= angle <= 135
        if action == "open":
            return state["activeScreen"] == "inner" and 175 <= angle <= 180
        return state["activeScreen"] == "cover" and 0 <= angle <= 5

    def set_hinge(self, action):
        # A command can move the hinge and then hang while collecting
        # display info. Verify the physical state before sending it again.
        try:
            state = self.control(action)
        except subprocess.TimeoutExpired:
            print(f"Duo {action} timed out. Checking hinge and display before continuing.")
            state = self.control("state", timeout=30)
            if not self.hinge_matches(state, action):
                state = self.control(action, timeout=60)
        require(self.hinge_matches(state, action), "Wrong display or hinge angle after " + action)
        return state

    def move(self, pose, previous=None):
        if pose == "stay":
            return self.control("state")
        if pose == "half":
            return self.set_hinge("half")
        if pose == "cycle":
            for _ in range(2):
                self.set_hinge("open")
                previous = self.set_hinge("close")
            pose = "cover"
        positions = {"cover": ("close", "portrait"), "wide": ("open", "landscape"),
                     "tall": ("open", "portrait"), "side": ("close", "landscape"),
                     "flipped": ("open", "landscape-flipped")}
        hinge, orientation = positions[pose]
        # Do not sweep an already open hinge on a wide-to-tall rotation,
        # or close it again immediately after preparing the cover for launch.
        state = previous if previous and self.hinge_matches(previous, hinge) else self.set_hinge(hinge)
        if state["orientation"] != orientation:
            try:
                state = self.control("rotate", orientation)
            except subprocess.CalledProcessError as exc:
                # When the keyboard moves to the cover, rotation may still
                # be settling. Recheck the sensor once, before any UI action.
                if f"the active screen did not rotate to {orientation} (" not in (exc.stderr or ""):
                    raise
                time.sleep(2)
                state = self.control("rotate", orientation)
        screen = "cover" if hinge == "close" else "inner"
        require(state["activeScreen"] == screen, "Wrong display for " + pose)
        require(state["orientation"] == orientation, "Wrong orientation for " + pose)
        require(self.hinge_matches(state, hinge), "Wrong hinge angle after rotation for " + pose)
        return state

    def capture(self, state, label, deadline):
        # simctl can time out even after the pose has settled. Never publish
        # its partial file, replay the hinge change or repeat a UI action.
        command = ("io", self.device, "screenshot", "--display=" + str(state["displayId"]))
        with tempfile.TemporaryDirectory(dir=RESULTS) as folder:
            image = Path(folder) / "frame.png"
            remaining = deadline - time.monotonic()
            require(remaining > 0, f"Pose did not settle in time to capture {label}")
            try:
                sim(*command, image, timeout=min(90, remaining))
            except subprocess.TimeoutExpired:
                remaining = deadline - time.monotonic()
                if remaining <= 30:
                    raise
                # A stalled simctl can also stall the next display query.
                # Share the original request budget and leave time to recapture.
                print(f"::warning::Screenshot of {label} timed out. Verifying display before retry.")
                current = self.control("state", timeout=min(90, remaining - 20))
                keys = ("activeScreen", "displayId", "orientation", "sizePoints", "hingeAngle")
                require(current["udid"] == self.device and all(current[key] == state[key] for key in keys),
                        f"Duo display changed while capturing {label}")
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise
                print(f"::warning::Retrying only the timed-out screenshot for {label}")
                image = Path(folder) / "retry.png"
                sim(*command, image, timeout=min(90, remaining))
            require(image.is_file() and image.stat().st_size > 20000, f"Missing or blank screenshot at {label}")
            data = image.read_bytes()
            require(data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR") and
                    data.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82"), f"Incomplete screenshot at {label}")
            width, height = struct.unpack_from(">II", data, 16)
            # Both Duo displays are 3x. Check the orientation as well as the screen.
            points = state["sizePoints"]
            require((width, height) == tuple(round(3 * p) for p in points),
                    f"Screenshot dimensions do not match the Duo display at {label}")
            image.replace(RESULTS / (label + ".png"))

    def snapshot(self, pose, label):
        require(re.fullmatch(r"[a-z0-9-]+", label), "Bad capture name")
        print("Duo request", label, pose)
        # Invalidate before any change or failed request. Only a successful
        # capture can supply a display for another frame in the same pose.
        previous, self.last_display = self.last_display, None
        prepared, self.prepared_cover = self.prepared_cover, None
        if pose == "prepareCover":
            # Do not capture SpringBoard or another app between tests.
            state = self.move("cover")
            width, height = state["sizePoints"]
            self.prepared_cover = state
            return f"ok {width} {height}"
        # Leave time for the response before XCTest's 290-second request limit.
        deadline = time.monotonic() + 265
        # A "stay" request changes neither hinge nor orientation. Requerying
        # the controller after foregrounding can block for minutes. Still
        # capture the actual display and check this frame's PNG dimensions.
        reuse = pose == "stay" and previous is not None
        if reuse:
            state = previous
        elif pose == "cover" and prepared is not None:
            state = self.move(pose, prepared)
        elif previous and pose in ("wide", "tall", "flipped", "side"):
            state = self.move(pose, previous)
        else:
            state = self.move(pose)
        time.sleep(1.2)
        self.capture(state, label, deadline)
        record = {k: state[k] for k in ("hingeAngle", "activeScreen", "sizePoints", "orientation")}
        if reuse:
            record["sameDisplayAs"] = self.records[-1]["name"]
        print("Duo pose", label, record)
        self.records.append(dict(name=label, **record))
        (RESULTS / "poses.json").write_text(json.dumps(self.records, indent=2) + "\n")
        # A runner with a stalled simulator can also stall a hashFiles scan.
        # Signal the first complete capture, even if a later assertion fails.
        if len(self.records) == 1:
            mark_output("has-fixtures")
        self.last_display = state
        width, height = record["sizePoints"]
        return f"ok {width} {height}"

    def run(self, command, deadline):
        self.last_display = self.prepared_cover = None
        processed = set()
        with subprocess.Popen(command, env=dict(os.environ, TEST_RUNNER_TIEBAPURE_DUO="1")) as test:
            while test.poll() is None:
                if time.monotonic() > deadline:
                    test.terminate()
                    raise TimeoutError("Duo tests timed out")
                for request in self.apps.glob("*/tmp/tiebapure-duo-*.pose"):
                    if request in processed or not request.is_file() or request.is_symlink():
                        continue
                    processed.add(request)
                    label = request.stem[len("tiebapure-duo-"):]
                    try:
                        status = self.snapshot(request.read_text(), label)
                    except Exception as exc:
                        print("Duo request failed", label, repr(exc), file=sys.stderr)
                        if isinstance(exc, subprocess.CalledProcessError):
                            print(exc.output, file=sys.stderr)
                        status = "failed"
                    if request.exists():
                        reply = request.with_suffix(".pose.done")
                        tmp = request.with_suffix(".pose.sending")
                        tmp.write_text(status)
                        tmp.replace(reply)
                time.sleep(0.2)
            require(test.returncode == 0, f"Duo test exit {test.returncode}")

    def verify_captures(self):
        names = {r["name"] for r in self.records}
        expected = {"reader-repeated", "reader-menu", "tabs-return", "movie-return", "search-return",
                    "reselect-selected", "reselect-actions", "reselect-flipped",
                    "foreground-wide", "foreground-scrolled", "foreground-return-1", "foreground-return-2",
                    "image-closed", "reply-return", "reply-continued", "reply-emoticons",
                    "resolution-return", "large-qr-return",
                    "hero-dismissed", "hero-return", "hero-list-return", "profile-reader", "subposts-return", "reselect-return"}
        require(expected <= names, f"Missing Duo checks: {sorted(expected - names)}")


class SimulatorBootFailure(RuntimeError):
    """The host failed before it could launch a single test."""


def dispose(device):
    # The runner is ephemeral. Bound cleanup even if CoreSimulator has stopped
    # responding after a failed first boot.
    for command in ("shutdown", "delete"):
        try:
            result = subprocess.run(["xcrun", "simctl", command, device], timeout=45, check=False)
            if command == "delete":
                return result.returncode == 0
        except subprocess.TimeoutExpired:
            print("Timed out during", command, device)
            if command == "delete":
                return False


def requested_runtime(model):
    if model == PHONE:
        return RUNTIME
    version = os.getenv("DUO_RUNTIME", "27.2")
    if version == "auto":
        # runner-images#15553. On this image only 1 of 12 Duo 27.2
        # jobs reached XCTest. Keep the dedicated Duo run on 27.2.
        if os.getenv("ImageVersion") == "20261216.0451.1":
            print("::notice::Using iOS 27.1 for Duo on image 20261216.0451.1 (runner-images#15553)")
            version = "27.1"
        else:
            version = "27.2"
    require(version in ("27.1", "27.2"), "Unsupported simulator runtime")
    return "com.apple.CoreSimulator.SimRuntime.iOS-" + version.replace(".", "-")


def runtime_for(state, model, runtime=RUNTIME):
    # iOS 27.2 ships a second runtime dedicated to the inner and cover displays.
    available = [r for r in state["runtimes"] if r["isAvailable"] and
                 (r["identifier"] == runtime or r["identifier"].startswith(runtime + "-"))]
    compatible = [r["identifier"] for r in available
                  if any(d["identifier"] == model for d in r.get("supportedDeviceTypes", []))]
    if not compatible:
        compatible = [r["identifier"] for r in available if not r.get("supportedDeviceTypes")]
    if model == PHONE:
        require(runtime in compatible, "No regular iPhone runtime for " + runtime)
        return runtime
    require(compatible, "No iPhone Duo runtime for " + runtime)
    return sorted(compatible, reverse=True)[0]


def wait_for_host(seconds=240):
    # xcode-27 can still be mounting runtimes after simctl list returns.
    # Avoid overlapping that burst with data migration (runner-images#15553).
    deadline = time.monotonic() + seconds
    while (load := os.getloadavg())[0] > 4 * (os.cpu_count() or 3):
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        print("Waiting for simulator host load to settle", load)
        time.sleep(min(30, remaining))


def duo_progress_window_incident(device):
    # A fresh Duo can report a terminal migration error even when the
    # only reported incident is the progress window. Never infer this from
    # "Booted" alone. Check this simulator's migration log and SpringBoard.
    reason = "Reporting migration failure due to migration progress window incident"
    log = sim("spawn", device, "log", "show", "--style", "compact", "--last", "5m",
              "--predicate", 'process == "com.apple.datamigrator" AND '
              'eventMessage CONTAINS[c] "Reporting migration failure"',
              stderr=subprocess.PIPE, timeout=60)
    failures = [line.strip() for line in log.splitlines() if "reporting migration failure" in line.lower()]
    if not failures or not all(line.endswith(reason) for line in failures):
        return False

    bundle = "com.apple.Preferences"
    launched = sim("launch", device, bundle, timeout=60)
    if not re.fullmatch(re.escape(bundle) + r": [1-9]\d*", launched):
        return False
    sim("terminate", device, bundle, timeout=30)
    print("::warning::Duo reported a migration progress window incident. "
          "Settings launched. Verifying the display and all test cases.")
    return True


def new_device(model, runtime, controller=None):
    # Bound the combined attempts for migration and initial screen startup.
    # Once a test starts, neither this function nor handoff can run again.
    reason = "Unable to start a fresh simulator for " + runtime
    for attempt in range(2):
        if attempt:
            wait_for_host(seconds=120)
        device = None
        try:
            print(f"Boot {attempt + 1}: {runtime} {model} load={os.getloadavg()}")
            name = "TiebaPure Duo CI" if model == DUO else "TiebaPure Phone CI"
            device = sim("create", name, model, runtime, timeout=150)
            require(re.fullmatch(r"[A-F0-9-]{36}", device), "Bad simctl device ID")
            data = None
            if model == DUO:
                # Locate only this fixture container before migration starts.
                groups = json.loads(sim("list", "devices", device, "-j"))["devices"]
                item, = [d for group in groups.values() for d in group if d["udid"] == device]
                data = Path(item["dataPath"])
            # Start and monitor migration with one command. A separate boot
            # can return before migration fails and hide its terminal status.
            status = sim("bootstatus", device, "-b", timeout=600)
            print(status[-500:], "load", os.getloadavg())
            ready = status.endswith("Finished") or "Device already booted" in status
            if "data migration failed" in status.lower():
                ready = (model == DUO and status.endswith("Data Migration Failed")
                         and duo_progress_window_incident(device))
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            print("Simulator boot error", str(exc)[:250])
        else:
            if ready:
                if model == PHONE:
                    return device, None
                driver = DuoDriver(device, controller, data)
                wait_for_host(seconds=150)
                try:
                    driver.wait_for_display()
                except SimulatorBootFailure as exc:
                    reason = str(exc)
                    print("Display startup error", reason)
                except Exception:
                    dispose(device)
                    raise
                else:
                    return device, driver
            else:
                reason = "Simulator migration did not finish on " + runtime
        if device and not dispose(device):
            # Do not boot another simulator alongside an unresponsive one.
            break
    raise SimulatorBootFailure(reason)


def iter_cases(report):
    pending = list(report["testNodes"])
    while pending:
        node = pending.pop()
        pending.extend(node.get("children", []))
        if node.get("nodeType") == "Test Case":
            yield node


def verify_cases(report, cases):
    # -only-testing can silently ignore a renamed test. A zero exit alone
    # is insufficient, especially for Duo tests gated on a runner variable.
    passed = set()
    for node in iter_cases(report):
        require(node.get("result") == "Passed", "Not passed: " + node["name"])
        passed.add(node["nodeIdentifier"].removesuffix("()"))
    for case in cases:
        name = case.split("/", 1)[1]
        require(any(t == name or t.startswith(name + "/") for t in passed), "Missing test: " + case)
    print("Verified", len(passed), "passing tests")
    return len(passed)


def duo_batches():
    # XCTest sorts methods independently of the -only-testing argument order.
    # On some hosts a reverse landscape rotation leaves SpringBoard waiting
    # 60 s before each subsequent touch, longer than the 24 s video itself.
    # Verify time-sensitive interactions first and reverse landscape last.
    unit = "TiebaPureTests/TiebaPureSmokeTests/"
    ui = "TiebaPureUITests/TiebaPureUITests/"
    timed = [
        ui + "testDuoMovieKeepsPauseAndCloseAvailable",
        ui + "testForegroundBackgroundKeepsFixtureContent",
        ui + "testForegroundKeepsTheHotCategoryUntilManualRefresh",
    ]
    folding = [
        unit + "testReaderNeedsTwoUsableColumnsAndEnoughVerticalSpace",
        unit + "testGalleryPagesUseTheWholeWindowWithUnequalSideInsets",
        unit + "testFullScreenPreviewTracksItsViewportWhenTheSamePageUnfolds",
        ui + "testDuoReaderReflowsWithoutLosingTheSelectedThread",
        ui + "testDuoSearchSurvivesTypingAndSubmission",
        ui + "testDuoUnsentReplySurvivesResizing",
        ui + "testDuoDarkTabsAndForumInput",
        ui + "testDuoExpandsTheVisiblePreviewOnlyWhenItNeedsMorePixels",
        ui + "testDuoImageZoomAndPagingThroughFold",
        ui + "testDuoAccessibleReaderAndLogin",
        ui + "testDuoProfileAndSourceKeepTheirNavigationDepth",
        ui + "testDuoSubpostSheetReturnsToTheSameThread",
        ui + "testDuoMediaDismissalReturnsToTheScrolledThumbnail",
    ]
    reverse = [ui + "testDuoExpandedHomeClosesThenRefreshes"]
    return [timed, folding, reverse]


def phone_cases():
    ui = "TiebaPureUITests/TiebaPureUITests/"
    return [
        "TiebaPureTests/HomeNavigationTests",
        ui + "testHomeReselectAtTopRefreshesOnlyAfterReturningFromAnotherTab",
        ui + "testSwitchingToHomeDoesNotTriggerReselectRefresh",
        ui + "testForegroundBackgroundKeepsFixtureContent",
        ui + "testForegroundKeepsTheHotCategoryUntilManualRefresh",
        ui + "testHomeTabReselectWithNormalAnimations",
        ui + "testHomeTabReselectFromDetailOnlyReturnsToFeed",
        ui + "testHomeTabReselectFromSearchOnlyReturnsToFeed",
        ui + "testHomeTabReselectDuringInFlightRefreshReturnsToTop",
        ui + "testHomeTabReselectAfterScrollingRefreshesContent",
        ui + "testHomeTabReselectInterruptsPaginationAndRefreshesImmediately",
        ui + "testHomeToolbarRefreshWorksAfterScrolling",
        ui + "testHomeTabAcceptsReselectionAcrossTheWholeButton",
        ui + "testHomeTabReselectRetriesTheVisibleHotCategory",
        ui + "testLandscapeReplyRemainsVisibleAboveKeyboard",
        ui + "testComposerKeepsChineseTextAcrossRapidTypingAndClearing",
        ui + "testComposerPaddingTransfersFocusBetweenTitleAndBody",
        ui + "testReplyActionsFitAboveKeyboardAtLargestTextSize",
        ui + "testForumInputCanDismissTheKeyboardWithoutEnteringTheForum",
        ui + "testScrollingThreadRecordsAndRestoresReadingPosition",
        ui + "testSavedReadingBannerExpiresWithoutReturningToTop",
        ui + "testSavedReadingBannerExpiresAtEndOfThread",
        ui + "testSavedReadingBannerFitsLargestTextAndReturnsToTop",
        ui + "testSavedReadingBannerClearsReplyBarAndHidesOnScroll",
        ui + "testDeepReplyLinksLandOnTheRequestedFloorWithoutSwiping",
        ui + "testForumThreadUserProfileRightSwipeNeverSkipsThread",
        ui + "testRepeatedUserProfileRightSwipesNeverSkipTheThread",
    ]


def phone_batches():
    # Keep each XCTest runner short. On iOS 27 a long chain of relaunches
    # can stall the first accessibility snapshot of an unrelated test.
    cases = phone_cases()
    size = 9
    return [cases[start:start + size] for start in range(0, len(cases), size)]


def exercise(model, runtime, folder):
    products = Path(os.environ["RUNNER_TEMP"]) / "simulator-tests.tar.gz"
    subprocess.run(["tar", "-xzf", products, "-C", folder], check=True, timeout=180)
    plans = list(folder.glob("TiebaPure*.xctestrun"))
    require(len(plans) == 1, "Expected one shared simulator test plan")
    xcode = ["xcodebuild", "-xctestrun", str(plans[0]), "-parallel-testing-enabled", "NO"]
    duo = model == DUO
    batches = duo_batches() if duo else phone_batches()
    controller = fetch_controller(folder) if duo else None
    wait_for_host()
    device, driver = new_device(model, runtime, controller)
    try:
        print("Testing", runtime, model, device)
        count = 0
        # Use the same simulator and binaries throughout. No batch or
        # failed assertion is retried. Keep a single overall time limit.
        deadline = time.monotonic() + (4600 if duo else 2700)
        for number, cases in enumerate(batches, start=1):
            results = folder / f"Test-{number}.xcresult"
            print(f"Batch {number}/{len(batches)}:", ", ".join(case.split("/")[-1] for case in cases))
            command = xcode + [
                "-destination", "platform=iOS Simulator,id=" + device, "-destination-timeout", "240",
                "-resultBundlePath", str(results), "test-without-building",
            ] + ["-only-testing:" + x for x in cases]
            if driver:
                driver.run(command, deadline)
            else:
                # Include the cold install and the timed reading checks
                # without charging simulator startup against XCTest.
                remaining = deadline - time.monotonic()
                require(remaining > 0, "iPhone test plan timed out")
                subprocess.run(command, check=True, timeout=remaining)
            report = read("xcrun", "xcresulttool", "get", "test-results", "tests", "--path", results)
            count += verify_cases(json.loads(report), cases)
        if driver:
            driver.verify_captures()
        print("Verified", count, "passing tests in total")
        return count, len(driver.records) if driver else 0
    finally:
        dispose(device)


def summarize(model, runtime, result):
    output = os.getenv("GITHUB_STEP_SUMMARY")
    if output:
        device = "iPhone Duo" if model == DUO else "iPhone 17"
        version = runtime.split("iOS-")[-1].split("-")
        with open(output, "a", encoding="utf-8") as report:
            print(f"### {device} · iOS {version[0]}.{version[1]}\n\n{result}", file=report)


def failed_cases(folder):
    # The temporary bundle disappears when the job exits. Report names only,
    # never attachment contents or diagnostic strings from the simulator.
    try:
        results = max(folder.glob("Test-*.xcresult"), key=lambda p: int(p.stem.split("-")[1]))
        raw = read("xcrun", "xcresulttool", "get", "test-results", "tests", "--path", results, timeout=30)
        return sorted({node["name"] for node in iter_cases(json.loads(raw))
                       if node.get("result") != "Passed" and re.fullmatch(r"test\w+(?:\(\))?", node["name"])})
    except (ValueError, KeyError, TypeError, AttributeError, OSError, subprocess.SubprocessError):
        # A runner may fail before it finishes writing a readable result.
        return []


def run_checks(model, runtime, folder):
    try:
        count, images = exercise(model, runtime, folder)
    except SimulatorBootFailure as exc:
        if model != DUO or os.getenv("ALLOW_DUO_HANDOFF") != "1":
            summarize(model, runtime, "模拟器启动失败，没有运行用例。")
            raise
        # Only the first job can hand off. The second must run all checks
        # successfully, including the individual XCResult and pose checks.
        print(f"::warning::{exc}. Running the Duo suite on a new host.")
        summarize(model, runtime, "模拟器启动失败。全部用例交给 `duo-fresh-host` 运行。")
        mark_output("needs-fresh-host")
    except Exception:
        names = failed_cases(folder)
        detail = "未通过的用例包括 " + "、".join(names) + "。" if names else ""
        summarize(model, runtime, f"检查未通过。{detail}请查看运行日志中的首条错误。")
        raise
    else:
        result = f"{count} 项测试全部通过。"
        if images:
            result += f"可下载 `duo-fixtures` 查看 {images} 张截图和对应的屏幕姿态。"
        summarize(model, runtime, result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=["iphone", "duo"])
    args = parser.parse_args()
    require(os.getenv("GITHUB_ACTIONS") == "true", "Use the iOS CI workflow")
    model = DUO if args.target == "duo" else PHONE
    if model == DUO:
        RESULTS.mkdir(parents=True, exist_ok=True)
    print(read("xcodebuild", "-version"))
    target = requested_runtime(model)
    runtime = runtime_for(json.loads(sim("list", "runtimes", "-j", timeout=180)), model, target)
    print("Using", runtime, model)
    with tempfile.TemporaryDirectory(prefix="tieba-ios27-") as tmp:
        run_checks(model, runtime, Path(tmp))


if __name__ == "__main__":
    main()
