#!/bin/bash
set -euo pipefail

name="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"
app="${2:-$PWD/build/$name.app}"
binary="$1/$name"
archs="$(xcrun lipo -archs "$binary")"
minimum="$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')"
if [[ "$archs" != arm64 || "$minimum" != "$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)" ]]; then
    printf 'Неподходящий исполняемый файл (%s, macOS %s). Проверьте архитектуру и версию в Info.plist.\n' "$archs" "$minimum" >&2
    exit 1
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for language in ru en; do
    plutil -lint "Resources/$language.lproj/"*.strings
    mkdir -p "$app/Contents/Resources/$language.lproj"
    install -m 644 "Resources/$language.lproj/"*.strings "$app/Contents/Resources/$language.lproj/"
done
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" \
    --platform macosx --minimum-deployment-target "$minimum" --target-device mac \
    --app-icon AppIcon --output-partial-info-plist .build/AppIcon.plist \
    --output-format human-readable-text --warnings --notices
install -m 644 Resources/TMDB.svg Resources/Credits.html "$app/Contents/Resources/"
install -m 644 LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
install -m 755 "$binary" "$app/Contents/MacOS/$name"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Merge .build/AppIcon.plist" "$app/Contents/Info.plist"
engine="build/BitwingEngine-5.3.1-arm64.zip"
if [[ -f "$engine" ]]; then
    (cd build && grep '  BitwingEngine-5.3.1-arm64.zip$' BitwingEngine.sha256 | shasum -a 256 -c -)
    binary_hash="$(unzip -p "$engine" qbittorrent-nox.app/Contents/MacOS/qbittorrent-nox | shasum -a 256 | cut -d ' ' -f1)"
    plutil -insert BitwingEngine -dictionary "$app/Contents/Info.plist"
    plutil -insert BitwingEngine.executable -string "$binary_hash" "$app/Contents/Info.plist"
    plutil -insert BitwingEngine.archive -string "$(shasum -a 256 "$engine" | cut -d ' ' -f1)" "$app/Contents/Info.plist"
    plutil -insert BitwingEngine.size -integer "$(stat -f %z "$engine")" "$app/Contents/Info.plist"
elif [[ "${BITWING_DISTRIBUTION:-}" == 1 ]]; then
    echo "Missing Bitwing engine. Run make engine first." >&2
    exit 1
fi
if [[ "${BITWING_DISTRIBUTION:-}" == 1 ]]; then
    test "${CODE_SIGN_IDENTITY:-}" = "-"
    /usr/libexec/PlistBuddy -c "Merge Scripts/Release/Updates.plist" "$app/Contents/Info.plist"
    mkdir -p "$app/Contents/Frameworks"
    framework="$app/Contents/Frameworks/Sparkle.framework"
    ditto "$1/Sparkle.framework" "$framework"
    # Thin the nested helpers as well as the framework, then verify Sparkle's own signature.
    while IFS= read -r -d '' executable; do
        architectures="$(xcrun lipo -archs "$executable")"
        echo "Packaging ${executable#"$framework/"} ($architectures)"
        if [[ "$architectures" == *x86_64* ]]; then
            xcrun lipo "$executable" -thin arm64 -output "$executable"
        fi
    done < <(find "$framework" -type f -perm -111 -print0)
    codesign --verify --deep --strict "$framework"
    install -m 644 .build/distribution/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
    xcrun strip -S "$app/Contents/MacOS/$name"
fi
plutil -lint "$app/Contents/Info.plist"
bash Scripts/extensions.sh "$app" "$minimum" "$1"
printf 'Готово  %s\n' "$app"
