"""Exercise the same IPA validation that runs before TestFlight upload."""

import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile


class IPASDKTests(unittest.TestCase):
    def check_ipa(self, sdk, minimum="26.0"):
        with tempfile.TemporaryDirectory() as directory:
            ipa = Path(directory) / "Poimi App.ipa"
            info = {"MinimumOSVersion": minimum}
            if sdk is not None:
                info["DTSDKName"] = sdk
            with ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/PoimiApp.app/Info.plist",
                                 plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            guard = Path(__file__).resolve().parents[1] / "check-ipa-sdk.py"
            return subprocess.run([sys.executable, guard, ipa], capture_output=True, text=True)

    def test_device_sdk(self):
        for sdk in ("iphoneos27.0", "iphoneos27.2", "iphoneos28.0"):
            with self.subTest(sdk=sdk):
                result = self.check_ipa(sdk)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_old_or_invalid_sdk(self):
        for sdk in ("iphoneos26.2", "iphonesimulator27.2", "iphoneos27beta", None):
            with self.subTest(sdk=sdk):
                result = self.check_ipa(sdk)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("DTSDKName", result.stderr)

    def test_preserves_ios_26_support(self):
        result = self.check_ipa("iphoneos27.2", minimum="27.0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("MinimumOSVersion", result.stderr)


if __name__ == "__main__":
    unittest.main()
