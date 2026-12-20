"""Check the signed release metadata against the app and return the DMG signature."""
import plistlib
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

folder = Path(sys.argv[1])
url = sys.argv[2]
info = plistlib.loads(Path("Resources/Info.plist").read_bytes())
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel = ET.parse(folder / "appcast.xml").find("channel")
if channel.findtext(sparkle + "bundleIdentifier") != info["CFBundleIdentifier"]:
    sys.exit("Wrong appcast bundle identifier")
item, = channel.findall("item")
for field, expected in {
    "version": info["CFBundleVersion"],
    "shortVersionString": info["CFBundleShortVersionString"],
    "minimumSystemVersion": info["LSMinimumSystemVersion"],
    "hardwareRequirements": "arm64",
}.items():
    if item.findtext(sparkle + field) != expected:
        sys.exit(f"Wrong appcast {field}")
enclosure, = item.findall("enclosure")
size = (folder / Path(url).name).stat().st_size
if enclosure.get("url") != url or enclosure.get("length") != str(size):
    sys.exit("The appcast download does not match the disk image")
print(enclosure.attrib[sparkle + "edSignature"])
