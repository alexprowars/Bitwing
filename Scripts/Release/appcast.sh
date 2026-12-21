#!/bin/bash
# Sign the exact DMG built by make dmg. Never repackage a signed download.
set -euo pipefail
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    export -n SPARKLE_PRIVATE_KEY
fi
bin=.build/distribution/Sparkle/bin
account=local.torrent.mac.bitwing
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
image="Bitwing-$version-arm64.dmg"
feed="$(plutil -extract SUFeedURL raw Scripts/Release/Updates.plist)"
repository="${feed%/releases/latest/download/appcast.xml}"
[[ "$repository" =~ ^https://github.com/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]]
prefix="$repository/releases/download/v$version/"
output="build/releases/v$version"
stage="$(mktemp -d "$PWD/.build/distribution/feed.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

if [[ -z "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    expected="$(plutil -extract SUPublicEDKey raw Scripts/Release/Updates.plist)"
    if [[ "$("$bin/generate_keys" --account "$account" -p)" != "$expected" ]]; then
        echo "The Bitwing signing key in Keychain does not match SUPublicEDKey." >&2
        exit 1
    fi
fi

function run_sparkle_tool() {
    local tool="$1"
    shift
    if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
        printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$bin/$tool" --ed-key-file - "$@"
    else
        "$bin/$tool" --account "$account" "$@"
    fi
}

cp "build/$image" "build/$image.sha256" "$stage/"
(cd "$stage" && shasum -a 256 -c "$image.sha256")
(cd build && shasum -a 256 -c BitwingEngine.sha256)
bash Scripts/Release/verify.sh "$stage/$image"
run_sparkle_tool generate_appcast --maximum-deltas 0 --download-url-prefix "$prefix" "$stage"
run_sparkle_tool sign_update --verify "$stage/appcast.xml"
signature="$(python3 Scripts/Release/check-feed.py "$stage" "$prefix$image")"
run_sparkle_tool sign_update --verify "$stage/$image" "$signature"
mkdir -p "$output"
cp build/BitwingEngine-5.3.1-arm64.zip build/BitwingEngine-source.tar build/BitwingEngine.sha256 "$output/"
mv "$stage/$image" "$stage/$image.sha256" "$stage/appcast.xml" "$output/"
echo "Signed release files  $PWD/$output"
