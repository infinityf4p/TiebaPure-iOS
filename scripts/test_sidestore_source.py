"""Offline regression checks for the Classic SideStore source."""
import hashlib
import json
from pathlib import Path
import plistlib
import runpy
import tempfile
import unittest
from zipfile import ZipFile

SCRIPT = runpy.run_path(str(Path(__file__).with_name("update-sidestore-source.py")))
update = SCRIPT["updated_source"]
BUNDLE_ID = SCRIPT["BUNDLE_ID"]


class SideStoreSourceTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.ipa = Path(directory.name) / "fixture.ipa"
        with ZipFile(self.ipa, "w") as ipa:
            root = "Payload/TiebaPure.app/"
            ipa.writestr(root + "Info.plist", plistlib.dumps({
                "CFBundleIdentifier": BUNDLE_ID,
                "CFBundleShortVersionString": "1.2.3",
                "MinimumOSVersion": "16.4",
                "NSPhotoLibraryAddUsageDescription": "保存图片",
            }))
            ipa.writestr(root + "PlugIns/Fixture.appex/Info.plist", plistlib.dumps({
                "NSCameraUsageDescription": "拍摄图片",
            }))
        name = "TiebaPure-v1.2.3-unsigned.ipa"
        self.asset = {
            "name": name,
            "url": f"https://github.com/{SCRIPT['REPO']}/releases/download/v1.2.3/{name}",
            "size": self.ipa.stat().st_size,
            "digest": "sha256:" + hashlib.sha256(self.ipa.read_bytes()).hexdigest(),
        }
        self.release = {
            "isDraft": False,
            "isPrerelease": False,
            "publishedAt": "2026-10-10T06:07:37Z",
            "tagName": "v1.2.3",
            "assets": [self.asset],
        }
        self.source = {"apps": [{
            "bundleIdentifier": BUNDLE_ID,
            "appPermissions": {"entitlements": [], "privacy": {"old": "removed"}},
            "versions": [{"version": "1.2.2"}, {"version": "1.2.3"}],
        }], "news": [{"title": "保留"}]}

    def test_preserves_metadata_and_updates_an_existing_version_once(self):
        text = update(self.ipa, self.release, self.source)
        data = json.loads(text)
        self.assertEqual(text, update(self.ipa, self.release, data))
        self.assertEqual(data["news"], [{"title": "保留"}])
        app, = data["apps"]
        self.assertEqual(app["appPermissions"]["privacy"], {
            "NSPhotoLibraryAddUsageDescription": "保存图片",
            "NSCameraUsageDescription": "拍摄图片",
        })
        self.assertEqual(app["versions"], [{
            "version": "1.2.3", "date": self.release["publishedAt"],
            "minOSVersion": "16.4", "size": self.asset["size"], "downloadURL": self.asset["url"],
        }, {"version": "1.2.2"}])

    def test_rejects_unpublished_or_mismatched_releases(self):
        for patch in ({"isDraft": True}, {"isPrerelease": True}, {"publishedAt": None}, {"tagName": "v2"}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                update(self.ipa, {**self.release, **patch}, self.source)

    def test_requires_one_matching_asset_and_a_matching_source(self):
        for assets in ([], [self.asset, self.asset]):
            with self.subTest(count=len(assets)), self.assertRaises(ValueError):
                update(self.ipa, {**self.release, "assets": assets}, self.source)
        self.source["apps"][0]["bundleIdentifier"] += ".other"
        with self.assertRaises(ValueError):
            update(self.ipa, self.release, self.source)

    def test_checks_published_origin_size_and_bytes(self):
        for patch in ({"url": "https://example.invalid/fixture.ipa"}, {"size": 0}, {"digest": None}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                update(self.ipa, {**self.release, "assets": [{**self.asset, **patch}]}, self.source)
        # A ZIP comment changes the archive while leaving all property lists readable.
        with ZipFile(self.ipa, "a") as ipa:
            ipa.comment = b"A"
        self.asset["size"] = self.ipa.stat().st_size
        self.asset["digest"] = "sha256:" + hashlib.sha256(self.ipa.read_bytes()).hexdigest()
        with ZipFile(self.ipa, "a") as ipa:
            ipa.comment = b"B"
        self.assertEqual(self.asset["size"], self.ipa.stat().st_size)
        with self.assertRaises(ValueError):
            update(self.ipa, self.release, self.source)
