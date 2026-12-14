"""Reject an incompatible signed Poimi IPA before TestFlight upload (ITMS-90725)."""

import plistlib
import re
import sys
from zipfile import ZipFile

with ZipFile(sys.argv[1]) as ipa:
    info = plistlib.loads(ipa.read("Payload/PoimiApp.app/Info.plist"))

sdk = info.get("DTSDKName")
minimum = info.get("MinimumOSVersion")
match = re.fullmatch(r"iphoneos([0-9]+)\.[0-9]+(?:\.[0-9]+)?", str(sdk))
if not match or int(match[1]) < 27:
    sys.exit(f"Expected iOS device SDK 27 or later, found DTSDKName={sdk!r}")
if minimum != "26.0":
    sys.exit(f"Expected iOS 26.0 deployment target, found MinimumOSVersion={minimum!r}")
print(f"Verified IPA built with {sdk} for iOS {minimum} and later.")
