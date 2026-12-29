"""Exercise both displays on a fresh iPhone Duo. Only synthetic data is used."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

RESULTS = Path("artifacts/duo")
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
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
    def __init__(self, device, controller):
        self.device = device
        self.controller = controller
        devices = json.loads(sim("list", "devices", "-j"))["devices"]
        data = next(d["dataPath"] for group in devices.values() for d in group if d["udid"] == device)
        self.apps = Path(data) / "Containers/Data/Application"
        self.records = []

    def control(self, *args):
        # During a hinge hand-off CoreSimulator briefly has no active screen.
        # Only retry this specific transient state, never an assertion or a tap.
        for attempt in range(3):
            try:
                response = read(sys.executable, self.controller, "-d", self.device,
                                *map(str, args), stderr=subprocess.PIPE, timeout=65)
                return json.loads(response)
            except subprocess.CalledProcessError as exc:
                print("Duo driver:", exc.stderr.strip(), file=sys.stderr)
                if attempt == 2 or "no display is active" not in exc.stderr:
                    raise
                time.sleep(1 + attempt)

    def move(self, pose):
        if pose == "stay":
            return self.control("state")
        if pose == "half":
            state = self.control("half")
            require(45 <= state["hingeAngle"] <= 135, "Unexpected half-open position")
            return state
        if pose == "cycle":
            for _ in range(2):
                self.control("open")
                self.control("close")
            pose = "cover"
        positions = {"cover": ("close", "portrait"), "wide": ("open", "landscape"),
                     "tall": ("open", "portrait"), "side": ("close", "landscape"),
                     "flipped": ("open", "landscape-flipped")}
        hinge, orientation = positions[pose]
        self.control(hinge)
        state = self.control("rotate", orientation)
        screen = "cover" if hinge == "close" else "inner"
        require(state["activeScreen"] == screen, "Wrong display for " + pose)
        require(state["orientation"] == orientation, "Wrong orientation for " + pose)
        return state

    def snapshot(self, pose, label):
        require(re.fullmatch(r"[a-z0-9-]+", label), "Bad capture name")
        print("Duo request", label, pose)
        state = self.move(pose)
        time.sleep(1.2)
        path = RESULTS / (label + ".png")
        sim("io", self.device, "screenshot", "--display=" + str(state["displayId"]), path)
        require(path.stat().st_size > 20000, f"Missing or blank screenshot at {label}")
        record = {k: state[k] for k in ("hingeAngle", "activeScreen", "sizePoints", "orientation")}
        print("Duo pose", label, record)
        self.records.append(dict(name=label, **record))
        (RESULTS / "poses.json").write_text(json.dumps(self.records, indent=2) + "\n")
        width, height = record["sizePoints"]
        return f"ok {width} {height}"

    def run(self, command):
        self.move("cover")
        processed = set()
        start = time.monotonic()
        with subprocess.Popen(command, env=dict(os.environ, TEST_RUNNER_TIEBAPURE_DUO="1")) as test:
            while test.poll() is None:
                if time.monotonic() - start > 4600:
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
        names = {r["name"] for r in self.records}
        expected = {"reader-repeated", "tabs-return", "movie-return", "search-return",
                    "image-closed", "reply-return", "resolution-return", "large-qr-return",
                    "hero-return", "profile-reader", "subposts-return", "reselect-return"}
        require(expected <= names, f"Missing Duo checks: {sorted(expected - names)}")


def boot_fresh_device(device):
    # Only the new, empty CI device created by main() reaches this function.
    # Retry a failed first boot before running tests, never a failed UI check.
    for attempt in range(3):
        if attempt:
            subprocess.run(["xcrun", "simctl", "shutdown", device], check=False, timeout=75)
            sim("erase", device, timeout=145)
        try:
            status = sim("bootstatus", device, "-b", timeout=260)
            if "Data Migration Failed" not in status:
                sim("spawn", device, "launchctl", "print", "system", timeout=40)
                return
            print("Data migration failed", status[-550:])
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            print("Duo boot error", str(exc)[:250])
    raise RuntimeError("Unable to start a fresh iPhone Duo simulator")


def exercise(device, folder):
    derived = folder / "build"
    xcode = ["xcodebuild", "-project", "TiebaPure.xcodeproj", "-scheme", "TiebaPure",
             "-destination", "platform=iOS Simulator,id=" + device,
             "-configuration", "Debug", "-derivedDataPath", str(derived), "-jobs", "3",
             "-parallel-testing-enabled", "NO", "-onlyUsePackageVersionsFromResolvedFile"]
    # Keep the device fresh. A long first build can put a headless Duo's
    # displays to sleep before the first test gets a chance to run.
    subprocess.run(xcode + ["-quiet", "build-for-testing"], check=True)
    app = derived / "Build/Products/Debug-iphonesimulator/TiebaPure.app"
    print("Simulator SDK", read("plutil", "-extract", "DTSDKName", "raw", app / "Info.plist"))
    unit = "TiebaPureTests/TiebaPureSmokeTests/"
    ui = "TiebaPureUITests/TiebaPureUITests/"
    cases = [
        unit + "testReaderNeedsTwoUsableColumnsAndEnoughVerticalSpace",
        unit + "testGalleryPagesUseTheWholeWindowWithUnequalSideInsets",
        unit + "testFullScreenPreviewTracksItsViewportWhenTheSamePageUnfolds",
        ui + "testDuoReaderReflowsWithoutLosingTheSelectedThread",
        ui + "testDuoSearchSurvivesTypingAndSubmission",
        ui + "testDuoUnsentReplySurvivesResizing",
        ui + "testDuoDarkTabsAndForumInput",
        ui + "testDuoMovieKeepsPauseAndCloseAvailable",
        ui + "testDuoExpandsTheVisiblePreviewOnlyWhenItNeedsMorePixels",
        ui + "testDuoImageZoomAndPagingThroughFold",
        ui + "testDuoAccessibleReaderAndLogin",
        ui + "testDuoExpandedHomeClosesThenRefreshes",
        ui + "testDuoProfileAndSourceKeepTheirNavigationDepth",
        ui + "testDuoSubpostSheetReturnsToTheSameThread",
        ui + "testDuoMediaDismissalReturnsToTheScrolledThumbnail",
    ]
    controller = fetch_controller(folder)
    boot_fresh_device(device)
    print("Duo ready", DEVICE)
    driver = DuoDriver(device, controller)
    driver.run(xcode + ["test-without-building"] + ["-only-testing:" + x for x in cases])


def main():
    require(os.getenv("GITHUB_ACTIONS") == "true", "Use the manual Duo check in iOS CI")
    RESULTS.mkdir(parents=True, exist_ok=True)
    print(read("xcodebuild", "-version"))
    state = json.loads(sim("list", "-j"))
    print("Duo models", [d["identifier"] for d in state["devicetypes"] if "Duo" in d["name"]])
    print("iOS runtimes", [(r["identifier"], r["buildversion"]) for r in state["runtimes"]
                           if "iOS" in r["identifier"] and r["isAvailable"]])
    # Some images ship a dedicated Duo runtime next to the generic one.
    candidates = [r["identifier"] for r in state["runtimes"] if r["isAvailable"]
                  and r["identifier"].startswith(RUNTIME)
                  and any(d["identifier"] == DEVICE for d in r.get("supportedDeviceTypes", []))]
    if not candidates:
        candidates = [r["identifier"] for r in state["runtimes"]
                      if r["isAvailable"] and r["identifier"].startswith(RUNTIME)]
    for runtime in sorted(candidates, reverse=True):
        try:
            device = sim("create", "TiebaPure Duo CI", DEVICE, runtime)
            print("Duo runtime", runtime)
            break
        except subprocess.CalledProcessError:
            continue
    else:
        raise RuntimeError("No iPhone Duo runtime for " + RUNTIME)
    require(len(device) == 36, "Unexpected simctl create result")
    try:
        with tempfile.TemporaryDirectory(prefix="tieba-duo-") as tmp:
            exercise(device, Path(tmp))
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", device], check=False)
        sim("delete", device)


if __name__ == "__main__":
    main()
