#!/bin/bash
set -euo pipefail

version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
image="Bitwing-$version-arm64.dmg"
mkdir -p build
stage="$(mktemp -d "$PWD/.build/distribution/stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bash Scripts/bundle.sh "$1" "$stage/Bitwing.app"
xcrun swift Scripts/Release/background.swift "$stage"
.build/distribution/venv/bin/dmgbuild -s Scripts/Release/dmg-settings.py \
    -D "stage=$stage" "Bitwing" "$stage/$image"
bash Scripts/Release/verify.sh "$stage/$image"
mv "$stage/$image" "build/$image"
(cd build && shasum -a 256 "$image" > "$image.sha256")
printf 'DMG  %s/build/%s\n' "$PWD" "$image"
