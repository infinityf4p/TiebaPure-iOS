import os, subprocess, json
from pathlib import Path
def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *args],text=True).strip()
model = os.environ["QA_MODEL"]
runtime = {"iPhone-17-Pro":"27-0","iPhone-18-Pro":"27-2","iPhone-Duo":"27-2-iPhone19-4"}[model]
definition = "com.apple.CoreSimulator.SimRuntime.iOS-" + runtime
models = next(r for r in json.loads(sim("list","runtimes","-j"))["runtimes"] if r["identifier"]==definition)
names = [d["identifier"].split(".")[-1] for d in models["supportedDeviceTypes"] if "iPhone" in d["identifier"]]
print("QA runtime",definition,names)
if model not in names:
    model = "iPhone-17" if "iPhone-17" in names else "iPhone-16-Pro"
print("QA testing", model, runtime)
udid = sim("create", "TiebaPure QA Home", "com.apple.CoreSimulator.SimDeviceType." + model,definition)
assert len(udid)==36
try:
    data=json.loads(sim("list", "devices", "-j"))["devices"]
    folder=Path(next(d["dataPath"] for group in data.values() for d in group if d["udid"]==udid))
    sim("boot",udid)
    print(sim("bootstatus",udid,"-b")[-150:])
    tests = ["testOrdinaryHomeReselectUsesTheRealTab", "testHomeTabReselectWithNormalAnimations",
             "testHomeTabReselectFromDetailOnlyReturnsToFeed", "testHomeTabReselectFromSearchOnlyReturnsToFeed",
             "testHomeTabReselectAfterScrollingRefreshesContent"]
    cmd = ["xcodebuild","-project","TiebaPure.xcodeproj","-scheme","TiebaPure","-destination",
           "platform=iOS Simulator,id="+udid,"-configuration","Debug","-derivedDataPath","/tmp/dd",
           "-jobs","3","-parallel-testing-enabled","NO","-onlyUsePackageVersionsFromResolvedFile",
           "-resultBundlePath","/tmp/home.xcresult","test"]
    result=subprocess.run(cmd+["-only-testing:TiebaPureUITests/TiebaPureUITests/"+x for x in tests])
    for path in folder.glob("Containers/Data/Application/*/tmp/tiebapure-qa-tabs.txt"):
        print("QA TAB EVENTS")
        for line in path.read_text().splitlines()[-240:]:
            print("QA:",line)
    if Path("/tmp/home.xcresult").exists():
        subprocess.run(["xcrun","xcresulttool","export","attachments","--path","/tmp/home.xcresult",
                        "--output-path","artifacts/tabs"],check=False)
    raise SystemExit(result.returncode)
finally:
    subprocess.run(["xcrun","simctl","shutdown",udid])
    sim("delete",udid)
