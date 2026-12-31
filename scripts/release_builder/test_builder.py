import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

from builder import (
    build_lock,
    enforce_supported_host,
    exclusive_publish_file,
    pkg_filename,
    source_snapshot,
    validate_config,
)
from config import (
    DEFAULT_BUNDLE_ID,
    DEFAULT_SIGNING_DIRECTORY,
    ReleaseError,
    load_project_config,
    normalize_release_notes,
    parse_version,
)
import signing

REPO_ROOT = Path(__file__).resolve().parents[2]


class BuilderChecks(unittest.TestCase):
    def setUp(self):
        self.project_config = load_project_config(REPO_ROOT)

    def test_configuration_and_version_contracts(self):
        config = dict(
            version="1.10.0",
            output_directory="/tmp/发布 output",
            release_notes=" 第一行  \r\n第二行\r",
        )
        checked = validate_config(config, self.project_config)
        self.assertEqual(checked["version"], "1.10.0")
        self.assertEqual(checked["release_notes"], "第一行\n第二行")
        self.assertEqual(checked["artifact_prefix"], "LaunchHub")
        self.assertGreater(parse_version("1.10.0"), parse_version("1.9.0"))

        rid1 = str(uuid.uuid4())
        rid2 = str(uuid.uuid4())
        f1 = pkg_filename("LaunchHub", "1.10.0", rid1)
        f2 = pkg_filename("LaunchHub", "1.10.0", rid2)
        self.assertTrue(f1.endswith(".pkg"))
        self.assertIn("-arm64-", f1)
        self.assertNotEqual(f1, f2)

        for key, value in [
            ("version", "1.0"),
            ("version", "01.0.0"),
            ("version", "1; rm -rf x"),
            ("output_directory", "relative/path"),
            ("release_notes", "   \n  "),
            ("release_notes", "bad\x07control"),
            ("release_notes", "x" * 20001),
            ("artifact_prefix", "../escape"),
        ]:
            with self.subTest(key=key, value=value), self.assertRaises(ReleaseError):
                validate_config(dict(config, **{key: value}), self.project_config)

        with self.assertRaises(ReleaseError):
            validate_config(dict(config, unknown_field="x"), self.project_config)

        self.assertEqual(normalize_release_notes("  hello\r\nworld  "), "hello\nworld")

    def test_host_platform_strict_arm64(self):
        with patch("builder.platform.system", return_value="Darwin"), patch("builder.platform.machine", return_value="arm64"):
            enforce_supported_host()
        with patch("builder.platform.system", return_value="Darwin"), patch("builder.platform.machine", return_value="x86_64"):
            with self.assertRaisesRegex(ReleaseError, "arm64"):
                enforce_supported_host()
        with patch("builder.platform.system", return_value="Linux"), patch("builder.platform.machine", return_value="arm64"):
            with self.assertRaisesRegex(ReleaseError, "arm64"):
                enforce_supported_host()

    def test_source_isolation_and_lock(self):
        with tempfile.TemporaryDirectory(prefix="launchhub-builder-check-") as temp:
            root = Path(temp) / "root"
            root.mkdir()
            work = Path(temp) / "work"
            work.mkdir()
            for directory in ("Sources", "Resources", "DockPlugin", "Tools", "config", "scripts", ".local", "dist", "release_signing"):
                (root / directory).mkdir()
            (root / "assets/pay").mkdir(parents=True)
            for file in (
                "Package.swift",
                "scripts/build.sh",
                "Sources/main.swift",
                "config/project.json",
                "assets/pay/WeChat.png",
                "assets/banner.png",
                ".local/private.json",
                "release_signing/key",
                "dist/old.pkg",
            ):
                (root / file).write_text("fixture")
            snapshot, archive_path, digest = source_snapshot(root, work)
            self.assertEqual((snapshot / "Sources/main.swift").read_text(), "fixture")
            self.assertEqual((snapshot / "assets/pay/WeChat.png").read_text(), "fixture")
            self.assertFalse((snapshot / "assets/banner.png").exists())
            self.assertTrue(archive_path.is_file())
            self.assertEqual(len(digest), 64)
            for directory in (".local", "dist", "release_signing"):
                self.assertFalse((snapshot / directory).exists())
            with build_lock(root):
                with self.assertRaises(ReleaseError):
                    with build_lock(root):
                        pass
            with build_lock(root):
                pass

    def test_exclusive_publish_refuses_overwrite(self):
        with tempfile.TemporaryDirectory(prefix="launchhub-publish-excl-") as temp:
            out = Path(temp)
            staged1 = out / ".stage-1.pkg"
            staged2 = out / ".stage-2.pkg"
            target = out / "LaunchHub-1.0.8-arm64-deadbeef.pkg"
            staged1.write_text("pkg-1")
            exclusive_publish_file(staged1, target)
            self.assertEqual(target.read_text(), "pkg-1")
            self.assertFalse(staged1.exists())

            staged2.write_text("pkg-2")
            with self.assertRaisesRegex(ReleaseError, "拒绝覆盖"):
                exclusive_publish_file(staged2, target)
            self.assertEqual(target.read_text(), "pkg-1")
            self.assertEqual(staged2.read_text(), "pkg-2")

    def test_signing_material_roundtrip_corruption_and_passive_keychain_states(self):
        with tempfile.TemporaryDirectory(prefix="launchhub-signing-check-") as temp:
            root = Path(temp)
            directory = root / DEFAULT_SIGNING_DIRECTORY
            directory.parent.mkdir()
            self.assertEqual(signing.inspect_signing(root, check_keychain=False)["status"], "uninitialized")
            material = signing._generate(shutil.which("openssl"))
            signing._persist(root, material)
            expected = material.public["certificate_sha1"]
            other = "0" * 40 if expected != "0" * 40 else "1" * 40

            with patch("signing._tools", return_value=("/usr/bin/security", "/usr/bin/openssl")), \
                 patch("signing._keychain", return_value=Path("/tmp/fake.keychain-db")):
                with patch("signing._inventory", return_value=({expected}, {expected}, {expected})):
                    state = signing.inspect_signing(root)
                    self.assertEqual(state["status"], "ready")
                    self.assertFalse(state["can_authorize"])
                with patch("signing._inventory", return_value=({expected}, {expected}, set())):
                    state = signing.inspect_signing(root)
                    self.assertEqual(state["status"], "needs_trust")
                    self.assertEqual(state["keychain_status"], "imported_untrusted")
                    self.assertTrue(state["can_authorize"])
                with patch("signing._inventory", return_value=(set(), set(), set())):
                    state = signing.inspect_signing(root)
                    self.assertEqual(state["status"], "needs_import")
                    self.assertTrue(state["can_authorize"])
                with patch("signing._inventory", return_value=({expected, other}, {expected}, {expected})):
                    state = signing.inspect_signing(root)
                    self.assertEqual(state["status"], "conflict")
                    self.assertFalse(state["can_authorize"])

            signing._validate_archive(root, signing._load(root), shutil.which("openssl"))
            with self.assertRaises(ReleaseError):
                signing._persist(root, material)
            private = directory / "identity.json"
            saved = private.read_bytes()
            private.unlink()
            with self.assertRaises(ReleaseError):
                signing.inspect_signing(root, check_keychain=False)
            private.write_bytes(saved)
            private.chmod(0o600)
            archive = directory / "identity.p12"
            archive.write_bytes(archive.read_bytes() + b"corrupted")
            with self.assertRaises(ReleaseError):
                signing.inspect_signing(root, check_keychain=False)

    def test_cancel_stops_owned_child(self):
        import time
        with tempfile.TemporaryDirectory(prefix="launchhub-cancel-check-") as temp:
            pidfile = Path(temp) / "pid"
            child_code = (
                "import os,time;from pathlib import Path;"
                f"Path({str(pidfile)!r}).write_text(str(os.getpid()));time.sleep(60)"
            )
            driver = (
                "import signal;from builder import run,cancelled,Cancelled;"
                "signal.signal(signal.SIGTERM,cancelled)\n"
                f"try: run([{sys.executable!r},'-c',{child_code!r}])\n"
                "except Cancelled: pass\n"
            )
            process = subprocess.Popen(
                [sys.executable, "-B", "-c", driver],
                cwd=Path(__file__).parent,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                deadline = time.monotonic() + 10
                while not pidfile.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertTrue(pidfile.exists(), "owned child did not start")
                pid = int(pidfile.read_text())
                process.terminate()
                _out, err = process.communicate(timeout=10)
                self.assertEqual(process.returncode, 0, err.decode())
                with self.assertRaises(ProcessLookupError):
                    os.kill(pid, 0)
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.communicate(timeout=10)
                if process.stdout:
                    process.stdout.close()
                if process.stderr:
                    process.stderr.close()


if __name__ == "__main__":
    unittest.main()
