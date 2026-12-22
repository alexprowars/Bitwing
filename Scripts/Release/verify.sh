#!/bin/bash
# Verify what a user would actually copy from the read-only disk image.
set -euo pipefail
image="$1"
trap 'echo "DMG verification failed at line $LINENO: $BASH_COMMAND" >&2' ERR

function expect_value() {
    if [[ "$2" != "$3" ]]; then
        printf 'Mismatch for %s. Expected <%s>, got <%s>\n' "$1" "$3" "$2" >&2
        exit 1
    fi
}

hdiutil verify "$image"
mkdir -p .build/distribution
mount="$(mktemp -d "$PWD/.build/distribution/verify.XXXXXXXX")"
trap 'rmdir "$mount"' EXIT
if diskutil image attach --help >/dev/null 2>&1; then
    diskutil image attach --mountOptions nobrowse --readOnly --mountPoint "$mount" "$image" >/dev/null
else
    hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$image" >/dev/null
fi
trap 'diskutil eject "$mount" >/dev/null && { [[ ! -d "$mount" ]] || rmdir "$mount"; }' EXIT

app="$mount/Bitwing.app"
engine="build/BitwingEngine-5.3.1-arm64.zip"
expect_value "engine archive" "$(plutil -extract BitwingEngine.archive raw "$app/Contents/Info.plist")" "$(shasum -a 256 "$engine" | cut -d ' ' -f1)"
expect_value "engine bytes" "$(plutil -extract BitwingEngine.size raw "$app/Contents/Info.plist")" "$(stat -f %z "$engine")"
expect_value "engine executable" "$(plutil -extract BitwingEngine.executable raw "$app/Contents/Info.plist")" "$(unzip -p "$engine" qbittorrent-nox.app/Contents/MacOS/qbittorrent-nox | shasum -a 256 | cut -d ' ' -f1)"
expect_value "Applications link" "$(readlink "$mount/Applications")" /Applications
test -s "$mount/.background.tiff"
test -s "$mount/.DS_Store"
test -s "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
cmp LICENSE "$app/Contents/Resources/LICENSE"
cmp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"
test -s "$app/Contents/Resources/Sparkle-LICENSE.txt"
test -d "$app/Contents/PlugIns/BitwingShare.appex"
codesign --verify --strict --deep "$app"
signature="$(codesign -dv "$app" 2>&1)"
grep -x 'Signature=adhoc' <<< "$signature"
otool -L "$app/Contents/MacOS/Bitwing" | grep -F '@rpath/Sparkle.framework/'
otool -l "$app/Contents/MacOS/Bitwing" | grep -F '@executable_path/../Frameworks'

python3 - "$app/Contents/Info.plist" Scripts/Release/Updates.plist <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
with open(sys.argv[2], "rb") as source:
    updates = plistlib.load(source)
for key in ("SUFeedURL", "SUPublicEDKey", "SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
    expected, actual = updates[key], info.get(key)
    if type(actual) is not type(expected) or actual != expected:
        sys.exit(f"Sparkle setting {key} mismatch. Expected {expected!r}, got {actual!r}")
print("Verified Sparkle feed URL, public key and signature requirements.")
PY
while IFS= read -r -d '' executable; do
    architectures="$(xcrun lipo -archs "$executable" | awk '{$1=$1; print}')"
    expect_value "${executable#"$app/"} architectures" "$architectures" arm64
    echo "Verified ${executable#"$app/"} ($architectures)"
done < <(find "$app" -type f -perm -111 -print0)
if LC_ALL=C grep -raFl "$HOME/" "$app"; then
    echo "Found a local home directory in the distributed bundle." >&2
    exit 1
fi
echo "Verified Bitwing, Sparkle, extensions and Applications link."
