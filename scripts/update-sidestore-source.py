#!/usr/bin/env python3
"""Update SideStore from the published, unsigned GitHub Release and its local IPA."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
REPO = "infinityf4p/TiebaPure-iOS"
SOURCE = ROOT / "source.json"
BUNDLE_ID = "dev.infinityf4p.tiebapure"
ICON = f"https://raw.githubusercontent.com/{REPO}/main/TiebaPure/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"


def updated_source(ipa, release, source):
    if release.get("isDraft") or release["isPrerelease"] or not release.get("publishedAt"):
        raise ValueError("Only a published stable release can update the source")
    with ZipFile(ipa) as archive:
        info = plistlib.loads(archive.read("Payload/TiebaPure.app/Info.plist"))
        privacy = {key: value for key, value in info.items() if key.endswith("UsageDescription")}
        for path in archive.namelist():
            if path.endswith(".appex/Info.plist"):
                extension = plistlib.loads(archive.read(path))
                privacy.update({k: v for k, v in extension.items() if k.endswith("UsageDescription")})
    version = info["CFBundleShortVersionString"]
    if release["tagName"] != f"v{version}" or info["CFBundleIdentifier"] != BUNDLE_ID:
        raise ValueError("The IPA must match the stable release and bundle identifier")
    name = f"TiebaPure-v{version}-unsigned.ipa"
    asset, = [item for item in release["assets"] if item["name"] == name]
    expected_url = f"https://github.com/{REPO}/releases/download/v{version}/{name}"
    if asset["url"] != expected_url or asset["size"] != ipa.stat().st_size:
        raise ValueError("Published asset URL or size mismatch")
    digest = hashlib.sha256()
    with ipa.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if asset.get("digest") != "sha256:" + digest.hexdigest():
        raise ValueError("Published IPA does not match the local SHA-256 digest")

    app, = source["apps"]
    if app["bundleIdentifier"] != BUNDLE_ID:
        raise ValueError("Unexpected source bundle identifier")
    source["iconURL"] = app["iconURL"] = ICON
    app["appPermissions"]["privacy"] = privacy
    # SideStore consumes the Classic format, without marketplace or build metadata.
    latest = {
        "version": version,
        "date": release["publishedAt"],
        "downloadURL": expected_url,
        "size": asset["size"],
        "minOSVersion": info["MinimumOSVersion"],
    }
    app["versions"] = [latest] + [v for v in app["versions"] if v["version"] != version]
    return json.dumps(source, ensure_ascii=False, indent=2) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path, nargs="?", default=ROOT / "build/TiebaPure-unsigned.ipa")
    parser.add_argument("--check", action="store_true", help="Validate without changing source.json")
    args = parser.parse_args()
    release = json.loads(subprocess.check_output([
        "gh", "release", "view", "--repo", REPO, "--json", "tagName,isDraft,isPrerelease,publishedAt,assets",
    ]))
    original = SOURCE.read_text(encoding="utf-8")
    updated = updated_source(args.ipa, release, json.loads(original))
    if updated == original:
        print("Source matches " + release["tagName"])
    elif args.check:
        raise SystemExit("source.json needs updating")
    else:
        SOURCE.write_text(updated, encoding="utf-8")


if __name__ == "__main__":
    main()
