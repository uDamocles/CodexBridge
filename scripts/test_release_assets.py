"""Offline checks for desktop release selection. No external publication."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parent
VERSION = subprocess.check_output([sys.executable, SCRIPTS / "release-version.py"], text=True).strip()
PREFIX = "codex-bridge-" + VERSION + "-"
DRAFT = runpy.run_path(str(SCRIPTS / "create-release-draft.py"))


class ReleaseAssets(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for suffix in ("android.apk", "source.tar.gz", "backend-windows-amd64-unsigned.zip", "backend-macos-arm64.tar.gz",
                       "backend-macos-intel.tar.gz", "backend-ubuntu-amd64.tar.gz",
                       "backend-ubuntu-arm64.tar.gz"):
            self.add_file(suffix)

    def add_file(self, suffix):
        path = self.root / (PREFIX + suffix)
        path.write_bytes(suffix.encode())
        return path

    def test_desktop_without_publisher_certificate(self):
        desktop = [self.add_file(suffix) for suffix in (
            "macos-arm64-unsigned.zip", "macos-intel-unsigned.zip",
            "windows-amd64-unsigned-setup.exe")]
        excluded = self.add_file("local-backup.zip")
        self.add_file("windows-amd64-debug.exe")
        with patch.dict(os.environ, RELEASE_TAG="v" + VERSION, GH_REPO="example/project",
                        RELEASE_ASSET_DIR=str(self.root)), patch.object(subprocess, "run") as call:
            DRAFT["main"]()
            call.assert_called_once()
            args = call.call_args.args[0]
            self.assertIn("--draft", args)
            self.assertNotIn(str(excluded), args)
            sums = (self.root / "SHA256SUMS").read_text().splitlines()
            self.assertEqual(len(sums), 10)
            for path in desktop:
                self.assertIn(str(path), args)
                self.assertIn(hashlib.sha256(path.read_bytes()).hexdigest() + "  " + path.name, sums)
        subprocess.run([sys.executable, SCRIPTS / "release-manifest.py", self.root], check=True)
        manifest = json.loads((self.root / "manifest.json").read_text())
        self.assertEqual(len(manifest["assets"]), 10)
        self.assertEqual(manifest["windowsHostBridge"], "experimental-native-amd64")
        self.assertCountEqual(manifest["withoutPublisherCertificate"], [p.name for p in desktop] + [PREFIX + "backend-windows-amd64-unsigned.zip"])
        for platform in ("macOS", "Windows"):
            self.assertEqual(manifest["desktopApplications"][platform], "ready")

    def test_host_does_not_count_as_windows_client(self):
        subprocess.run([sys.executable, SCRIPTS / "release-manifest.py", self.root], check=True)
        manifest = json.loads((self.root / "manifest.json").read_text())
        self.assertEqual(manifest["desktopApplications"]["Windows"], "requires-native-build")

    def test_universal_mac_and_ubuntu_bundle(self):
        mac = self.add_file("macos-universal-unsigned.zip")
        deb = self.add_file("ubuntu-amd64.deb")
        subprocess.run([sys.executable, SCRIPTS / "release-manifest.py", self.root], check=True)
        manifest = json.loads((self.root / "manifest.json").read_text())
        self.assertEqual(manifest["version"], VERSION)
        self.assertGreater(manifest["buildNumber"], 0)
        self.assertEqual(manifest["desktopApplications"]["macOS"], "ready")
        self.assertEqual(manifest["desktopApplications"]["Ubuntu"], "ready")
        self.assertTrue({mac.name, deb.name} <= {p["file"] for p in manifest["assets"]})

    def test_signed_desktop_remains_supported(self):
        for suffix in ("macos-arm64.dmg", "macos-intel.dmg", "windows-amd64-setup.exe"):
            asset = self.add_file(suffix)
            self.assertIn(asset, DRAFT["select_assets"](self.root, VERSION))

    def test_incomplete_release_fails(self):
        (self.root / (PREFIX + "source.tar.gz")).unlink()
        with self.assertRaises(ValueError):
            DRAFT["select_assets"](self.root, VERSION)


if __name__ == "__main__":
    unittest.main()
