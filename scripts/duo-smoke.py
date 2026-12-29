"""Exercise both displays on a fresh iPhone Duo. Only synthetic data is used."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

BUNDLE = "dev.infinityf4p.tiebapure"
RESULTS = Path("artifacts/duo")
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-1"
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


class GalleryRun:
    def __init__(self, device, controller):
        self.device = device
        self.controller = controller
        self.records = []

    def control(self, *args):
        return read(sys.executable, self.controller, "-d", self.device, *map(str, args))

    def launch(self, *args):
        result = sim("launch", "--terminate-running-process", self.device, BUNDLE,
                     "UITEST_USE_FIXTURES", "UITEST_RESET_BLOCKLIST", "UITEST_RESET_BROWSING_HISTORY",
                     "UITEST_RESET_LOCAL_THREAD_LIBRARY", "UITEST_RESET_APPEARANCE",
                     "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", *args,
                     env=dict(os.environ, SIMCTL_CHILD_TIEBAPURE_FIXTURE_SCENARIO="success"))
        require(result.startswith(BUNDLE + ": "), result)
        self.pid = int(result.split(": ")[-1])
        time.sleep(6)

    def snapshot(self, label, screen=None):
        time.sleep(2)
        state = json.loads(self.control("state"))
        if screen:
            require(state["activeScreen"] == screen, f"{label} did not move to {screen}")
        path = RESULTS / (label + ".png")
        self.control("screenshot", path)
        os.kill(self.pid, 0)  # Check that the same simulator process survived the transition.
        require(path.stat().st_size > 20000, f"Missing or blank screenshot at {label}")
        record = {k: state[k] for k in ("hingeAngle", "activeScreen", "sizePoints", "orientation")}
        print(label, record)
        self.records.append(dict(name=label, **record))
        (RESULTS / "poses.json").write_text(json.dumps(self.records, indent=2) + "\n")
        return state["sizePoints"]

    def cover(self):
        self.control("close")
        self.control("rotate", "portrait")

    def run(self):
        self.launch()
        self.cover()
        self.snapshot("home-cover", "cover")
        self.control("open")
        self.snapshot("home-open", "inner")
        self.control("rotate", "landscape")
        self.snapshot("home-landscape", "inner")
        self.control("rotate", "portrait")
        self.snapshot("home-portrait", "inner")
        self.control("half")
        self.snapshot("home-half")
        self.cover()
        self.snapshot("home-return", "cover")

        self.launch("UITEST_IMAGE_VIEWER", "UITEST_IMAGE_VIEWER_MULTIPLE")
        width, height = self.snapshot("gallery-source", "cover")
        self.control("tap", width / 2, height / 2)
        self.snapshot("gallery-cover", "cover")
        self.control("open")
        self.snapshot("gallery-open", "inner")
        self.control("rotate", "landscape")
        self.snapshot("gallery-landscape", "inner")
        self.control("rotate", "portrait")
        width, height = self.snapshot("gallery-portrait", "inner")
        self.control("swipe", width * 0.8, height / 2, width * 0.18, height / 2)
        self.snapshot("gallery-second", "inner")
        self.control("half")
        self.snapshot("gallery-half")
        self.cover()
        width, height = self.snapshot("gallery-closed", "cover")
        self.control("tap", width / 2, height / 2)
        self.snapshot("gallery-dismissed", "cover")


def exercise(device, folder):
    derived = folder / "build"
    xcode = ["xcodebuild", "-project", "TiebaPure.xcodeproj", "-scheme", "TiebaPure",
             "-destination", "platform=iOS Simulator,id=" + device,
             "-configuration", "Debug", "-derivedDataPath", str(derived), "-jobs", "3",
             "-parallel-testing-enabled", "NO", "-onlyUsePackageVersionsFromResolvedFile"]
    sim("boot", device)
    status = sim("bootstatus", device, "-b", timeout=620)
    require("Data Migration Failed" not in status, "Simulator boot failed")
    print("Duo ready", DEVICE, RUNTIME)
    subprocess.run(xcode + ["-quiet", "build-for-testing"], check=True)
    app = derived / "Build/Products/Debug-iphonesimulator/TiebaPure.app"
    print("Simulator SDK", read("plutil", "-extract", "DTSDKName", "raw", app / "Info.plist"))
    sim("install", device, app)
    try:
        GalleryRun(device, fetch_controller(folder)).run()
    finally:
        subprocess.run(["xcrun", "simctl", "terminate", device, BUNDLE], check=False)
        unit = "TiebaPureTests/TiebaPureSmokeTests/"
        ui = "TiebaPureUITests/TiebaPureUITests/"
        cases = [
            unit + "testPhoneReaderNeedsTwoUsableColumnsAndEnoughVerticalSpace",
            unit + "testGalleryPagesUseTheWholeWindowWithUnequalSideInsets",
            ui + "testLaunchShowsHomeWithoutLoginAndRootTabs",
            ui + "testFullScreenImagePagingDoesNotConflictWithDismissGesture",
            ui + "testQRLoginCanRefreshSwitchMethodsAndRetryValidation",
        ]
        subprocess.run(xcode + ["test-without-building"] + ["-only-testing:" + x for x in cases],
                       check=True)


def main():
    require(os.getenv("GITHUB_ACTIONS") == "true", "Use the manual Duo check in iOS CI")
    RESULTS.mkdir(parents=True, exist_ok=True)
    print(read("xcodebuild", "-version"))
    state = json.loads(sim("list", "-j"))
    print("Duo models", [d["identifier"] for d in state["devicetypes"] if "Duo" in d["name"]])
    print("iOS runtimes", [(r["identifier"], r["buildversion"]) for r in state["runtimes"]
                           if "iOS" in r["identifier"] and r["isAvailable"]])
    device = sim("create", "TiebaPure Duo CI", DEVICE, RUNTIME)
    require(len(device) == 36, "Unexpected simctl create result")
    try:
        with tempfile.TemporaryDirectory(prefix="tieba-duo-") as tmp:
            exercise(device, Path(tmp))
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", device], check=False)
        sim("delete", device)


if __name__ == "__main__":
    main()
