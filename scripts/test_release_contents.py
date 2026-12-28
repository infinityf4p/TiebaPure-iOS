import tempfile
import unittest
from pathlib import Path

from verify_release_contents import verify_bundle


class ReleaseContentsTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = Path(folder.name) / "TiebaPure.app"
        self.extension = self.app / "PlugIns/TiebaPureOpenIn.appex/TiebaPureOpenIn"
        self.extension.parent.mkdir(parents=True)
        self.executable = self.app / "TiebaPure"
        for binary in (self.executable, self.extension):
            binary.write_bytes(b"\x00release\xff")

    def test_accepts_production_resources(self):
        (self.app / "Assets.car").write_bytes(b"art")
        verify_bundle(self.app)

    def test_detects_zoom_and_animation_test_switches_in_binary_data(self):
        for marker in (b"UITEST_ZOOM_DIAGNOSTICS", b"UITEST_DISABLE_ANIMATIONS"):
            with self.subTest(marker=marker):
                self.executable.write_bytes(b"\xff\x00" + marker + b"\x00")
                with self.assertRaisesRegex(ValueError, "UITEST_"):
                    verify_bundle(self.app)

    def test_checks_extension_too(self):
        self.extension.write_bytes(b"TIEBAPURE_FIXTURE_ACCOUNT")
        with self.assertRaisesRegex(ValueError, "TiebaPureOpenIn"):
            verify_bundle(self.app)

    def test_rejects_nested_test_movies_and_bundles(self):
        resources = self.app / "Resources"
        resources.mkdir()
        for name in ("reader-wide.mp4", "reader-tall.mp4", "Other.xctest"):
            with self.subTest(name=name):
                path = resources / name
                path.touch()
                with self.assertRaisesRegex(ValueError, "Test resource"):
                    verify_bundle(self.app)
                path.unlink()
