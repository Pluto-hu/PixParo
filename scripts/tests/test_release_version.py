import importlib.util
import plistlib
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("release_version", Path(__file__).resolve().parents[1] / "check-release-version.py")
release_version = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release_version)


class ReleaseVersionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.sources = self.root / "Sources/SampleStride"
        self.sources.mkdir(parents=True)
        self.write_version()

    def write_version(self, version="0.1.0", build="1", plist_version=None, plist_build=None):
        (self.sources / "AppVersion.swift").write_text(
            f'enum AppVersion {{\n static let marketingVersion = "{version}"\n static let buildNumber = "{build}"\n}}\n')
        with (self.sources / "Info.plist").open("wb") as file:
            plistlib.dump({"CFBundleShortVersionString": plist_version or version,
                           "CFBundleVersion": plist_build or build}, file)

    def test_consistent_versions_and_matching_tag(self):
        self.assertEqual(release_version.read_version(self.root, "v0.1.0"), ("0.1.0", "1"))

    def test_tag_cannot_publish_different_version_or_arbitrary_ref(self):
        for tag in ["v0.1.1", "0.1.0", "main", "refs/tags/v0.1.0", "v0.1.0-rc.1", "v0.1.0\n"]:
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                release_version.read_version(self.root, tag)

    def test_app_and_bundle_versions_must_match(self):
        self.write_version(plist_version="0.2.0")
        with self.assertRaises(ValueError):
            release_version.read_version(self.root)
        self.write_version(plist_build="2")
        with self.assertRaises(ValueError):
            release_version.read_version(self.root)

    def test_invalid_version_and_build_numbers_are_rejected(self):
        for version, build in [("01.0.0", "1"), ("0.1", "1"), ("0.1.0", "0"), ("0.1.0", "-1"), ("0.1.0", "1a")]:
            self.write_version(version=version, build=build)
            with self.subTest(version=version, build=build), self.assertRaises(ValueError):
                release_version.read_version(self.root)

    def test_missing_source_version_is_rejected(self):
        (self.sources / "AppVersion.swift").write_text("enum AppVersion {}")
        with self.assertRaisesRegex(ValueError, "Missing"):
            release_version.read_version(self.root)
