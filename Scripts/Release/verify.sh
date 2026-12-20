#!/bin/bash
# Verify what a user would actually copy from the read-only disk image.
set -euo pipefail
image="$1"
mount="$(mktemp -d "$PWD/.build/distribution/verify.XXXXXXXX")"
hdiutil verify "$image"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$image" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null && rmdir "$mount"' EXIT

app="$mount/Bitwing.app"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.background.tiff"
test -s "$mount/.DS_Store"
test -s "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
test -s "$app/Contents/Resources/Sparkle-LICENSE.txt"
test -d "$app/Contents/PlugIns/BitwingShare.appex"
codesign --verify --strict --deep "$app"
signature="$(codesign -dv "$app" 2>&1)"
grep -x 'Signature=adhoc' <<< "$signature"
otool -L "$app/Contents/MacOS/Bitwing" | grep -F '@rpath/Sparkle.framework/'
otool -l "$app/Contents/MacOS/Bitwing" | grep -F '@executable_path/../Frameworks'

for key in SUFeedURL SUPublicEDKey SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    test "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" = \
         "$(plutil -extract "$key" raw Scripts/Release/Updates.plist)"
done
while IFS= read -r -d '' binary; do
    test "$(xcrun lipo -archs "$binary")" = arm64
done < <(find "$app" -type f -perm -111 -print0)
if LC_ALL=C grep -raFl "$HOME/" "$app"; then
    echo "Found a local home directory in the distributed bundle." >&2
    exit 1
fi
echo "Verified Bitwing, Sparkle, extensions and Applications link."
