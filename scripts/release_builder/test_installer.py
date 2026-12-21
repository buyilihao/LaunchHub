import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time
import unittest
import uuid
import xml.etree.ElementTree as ET

from builder import run
from config import DEFAULT_BUNDLE_ID, ReleaseError
from installer import COMPONENT_NAME, PACKAGE_ID, create_installer, expand_installer


class InstallerChecks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="back2launch-installer-check-")
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.root = Path(cls.temporary.name)
        cls.app = cls.root / "source/Back2Launch.app"
        contents = cls.app / "Contents"
        (contents / "Resources").mkdir(parents=True)
        (contents / "MacOS").mkdir()
        (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier=DEFAULT_BUNDLE_ID,
            CFBundleName="Back2Launch",
            CFBundleExecutable="Back2Launch",
            CFBundlePackageType="APPL",
            CFBundleShortVersionString="2.3.4",
            CFBundleVersion="20",
            LSMinimumSystemVersion="14.0",
        )))
        (contents / "Resources/ReleaseNotes.txt").write_text("自动退出旧版\n保留布局\n", encoding="utf-8")
        executable = contents / "MacOS/Back2Launch"
        executable.write_text("#!/bin/sh\nexit 0\n")
        executable.chmod(0o755)
        (contents / "Resources/notes-link").symlink_to("ReleaseNotes.txt")
        cls.work = cls.root / "work"
        cls.work.mkdir()
        cls.package = cls.root / "Back2Launch-2.3.4-arm64-deadbeef.pkg"
        cls.extracted = create_installer(cls.app, cls.package, cls.work, "arm64", run)

    def test_real_package_structure_scripts_and_arm64_only(self):
        with self.assertRaisesRegex(ReleaseError, "arm64"):
            create_installer(self.app, self.root / "bad.pkg", self.root / "bad-work", "x86_64", run)

        expanded = self.work / "installer-expanded"
        distribution = ET.parse(expanded / "Distribution").getroot()
        self.assertEqual(distribution.find("./pkg-ref/must-close/app").get("id"), DEFAULT_BUNDLE_ID)
        domains = distribution.find("domains")
        self.assertEqual(
            domains.attrib,
            dict(enable_anywhere="false", enable_currentUserHome="false", enable_localSystem="true"),
        )
        package_info = ET.parse(expanded / COMPONENT_NAME / "PackageInfo").getroot()
        self.assertEqual(package_info.get("install-location"), "/Applications")
        self.assertEqual(package_info.get("identifier"), PACKAGE_ID)
        self.assertEqual(package_info.get("version"), "2.3.4")
        self.assertEqual(package_info.get("relocatable"), "false")
        self.assertEqual(package_info.find("./scripts/preinstall").get("file"), "./preinstall")
        self.assertEqual(package_info.find("./scripts/postinstall").get("file"), "./postinstall")

        for script_name in ("preinstall", "postinstall"):
            script = expanded / COMPONENT_NAME / "Scripts" / script_name
            self.assertTrue(os.access(script, os.X_OK))
            run(["/bin/bash", "-n", script], capture=True)

        choices = plistlib.loads(
            run(["/usr/sbin/installer", "-showChoicesXML", "-pkg", self.package, "-target", "/"], capture=True).encode()
        )
        def flatten(items):
            for item in items:
                yield item
                yield from flatten(item["childItems"])
        choice = next(item for item in flatten(choices) if item["choiceIdentifier"] == PACKAGE_ID)
        self.assertEqual(choice["choiceIsSelected"], 1)
        self.assertTrue(choice["choiceIsEnabled"])

    def test_corrupt_package_is_reported(self):
        package = self.root / "corrupt.pkg"
        package.write_bytes(b"not a package")
        with self.assertRaisesRegex(ReleaseError, "pkgutil.*失败"):
            expand_installer(package, self.root / "corrupt-expanded", run)

    def test_preinstall_gracefully_stops_running_app_and_postinstall_verifies_launch(self):
        volume = self.root / "launch-volume"
        app = volume / "Applications/Back2Launch.app"
        shutil.copytree(self.app, app, symlinks=True)
        info_path = app / "Contents/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info["CFBundleIdentifier"] = "local.back2launch.Back2Launchpad.InstallCheck." + uuid.uuid4().hex
        info["LSUIElement"] = True
        info_path.write_bytes(plistlib.dumps(info))

        executable = app / "Contents/MacOS/Back2Launch"
        executable.write_text(
            "#!/bin/bash\nset -euo pipefail\n"
            'trap "exit 0" TERM INT\n'
            '/usr/bin/id -u > "${0%/Contents/MacOS/Back2Launch}/../launch-uid"\n'
            "sleep 15 &\nwait $!\n"
        )
        executable.chmod(0o755)
        run(["codesign", "--force", "--sign", "-", app], capture=True)

        preinstall = self.work / "installer-expanded" / COMPONENT_NAME / "Scripts/preinstall"
        postinstall = self.work / "installer-expanded" / COMPONENT_NAME / "Scripts/postinstall"

        # 1. Start a live test instance, then verify preinstall exits it cleanly.
        proc = subprocess.Popen([str(executable)])
        try:
            marker = app.parent / "launch-uid"
            deadline = time.monotonic() + 5
            while not marker.exists() and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertTrue(marker.exists())
            marker.unlink()

            run(["/bin/bash", preinstall, self.package, "/Applications", volume], capture=True)
            proc.wait(timeout=5)
            self.assertEqual(proc.returncode, 0)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()

        # 2. Verify postinstall launches app in desktop session and confirms running process.
        run(["/bin/bash", postinstall, self.package, "/Applications", volume], capture=True)
        marker = app.parent / "launch-uid"
        self.assertTrue(marker.exists(), "postinstall did not launch the installed application")
        desktop_uid = run(["/usr/bin/stat", "-f", "%u", "/dev/console"], capture=True).strip()
        self.assertEqual(marker.read_text().strip(), desktop_uid)

        # Clean up the launched test instance using preinstall.
        run(["/bin/bash", preinstall, self.package, "/Applications", volume], capture=True)
        marker.unlink()

        # 3. Verify damaged bundle is rejected before launch.
        executable.write_text(executable.read_text() + "\n# damaged after signing\n")
        with self.assertRaisesRegex(ReleaseError, "bash.*失败"):
            run(["/bin/bash", postinstall, self.package, "/Applications", volume], capture=True)
        self.assertFalse(marker.exists(), "a damaged installation must not be launched")


if __name__ == "__main__":
    unittest.main()
