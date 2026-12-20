#!/bin/bash
# Called by bundle.sh after installing the application resources.
set -euo pipefail

app="$1"
minimum="$2"
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identities="$(security find-identity -v -p codesigning | awk '/Apple Development:/ {print $2}')"
    if [[ -n "$identities" && "$identities" != *$'\n'* ]]; then
        identity="$identities"
    else
        identity="-"
    fi
fi
group=""
if [[ "$identity" != "-" ]]; then
    # Derive the team from the actual signature, never from the account name.
    install -m 755 "$app/Contents/MacOS/Bitwing" .build/BitwingSigningProbe
    codesign --force --sign "$identity" --timestamp=none .build/BitwingSigningProbe
    team="$(codesign -dv .build/BitwingSigningProbe 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid signing team" >&2; exit 1; }
    group="$team.local.torrent.mac"
else
    echo "Ad hoc signature. Set CODE_SIGN_IDENTITY to enable the widget's shared container." >&2
fi

function configure_signature() {
    local bundle="$1" kind="$2" rights=".build/$2.entitlements"
    {
        printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
        if [[ "$kind" != "Bitwing" ]]; then
            printf '%s\n' '<key>com.apple.security.app-sandbox</key><true/>'
        fi
        if [[ "$kind" != "Share" && -n "$group" ]]; then
            printf '<key>com.apple.security.application-groups</key><array><string>%s</string></array>\n' "$group"
        fi
        printf '%s\n' '</dict></plist>'
    } > "$rights"
    if [[ "$kind" != "Share" && -n "$group" ]]; then
        plutil -insert BitwingAppGroup -string "$group" "$bundle/Contents/Info.plist"
    fi
    codesign --force --sign "$identity" --timestamp=none --entitlements "$rights" "$bundle"
    codesign --verify --strict "$bundle"
}

for kind in Share Widget; do
    # A distributable ad hoc signature has no shared App Group for WidgetKit.
    if [[ "$kind" == Widget && "${BITWING_DISTRIBUTION:-}" == 1 ]]; then continue; fi
    name="Bitwing$kind"
    extension="$app/Contents/PlugIns/$name.appex"
    contents="$extension/Contents"
    mkdir -p "$contents/MacOS" "$contents/Resources"
    install -m 644 "Extensions/$kind/Info.plist" "$contents/Info.plist"
    for field in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion; do
        plutil -insert "$field" -string "$(plutil -extract "$field" raw Resources/Info.plist)" "$contents/Info.plist"
    done
    for language in ru en; do
        mkdir -p "$contents/Resources/$language.lproj"
        install -m 644 "Resources/$language.lproj/Localizable.strings" "$contents/Resources/$language.lproj/"
    done
    flags=(-swift-version 6 -parse-as-library -target "arm64-apple-macos$minimum" -application-extension -O -module-name "$name")
    if [[ "$kind" == Widget ]]; then
        flags+=(Sources/Bitwing/Core/ActivitySnapshot.swift)
    else
        flags+=(-Xlinker -e -Xlinker _NSExtensionMain)
    fi
    xcrun --sdk macosx swiftc "${flags[@]}" Extensions/"$kind"/*.swift -o "$contents/MacOS/$name"
    configure_signature "$extension" "$kind"
done

# SwiftPM emits the constant values. The final bundle and metadata are assembled here.
find "$PWD/Sources/Bitwing" -name '*.swift' | sort > .build/Bitwing.sources
intermediates="$(dirname "$(dirname "$3")")/Intermediates.noindex/Bitwing.build/Release"
find "$intermediates" -path '*/Bitwing-p.build/Objects-normal/arm64/*.swiftconstvalues' | sort > .build/Bitwing.constants
test -s .build/Bitwing.constants
xcrun appintentsmetadataprocessor --output "$app/Contents/Resources" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")" \
    --module-name Bitwing --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --platform-family macOS --deployment-target "$minimum" --target-triple "arm64-apple-macos$minimum" \
    --source-file-list "$PWD/.build/Bitwing.sources" --swift-const-vals-list "$PWD/.build/Bitwing.constants" --force
test -s "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
configure_signature "$app" Bitwing
codesign --verify --deep --strict "$app"
