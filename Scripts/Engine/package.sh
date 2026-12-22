#!/bin/bash
# Keep the server outside Bitwing.app. Its exact archive digest goes into the signed app.
set -euo pipefail

work="$PWD/.build/engine"
stage="$(mktemp -d "$work/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
output="$PWD/build"
mkdir -p "$output"
app="$stage/qbittorrent-nox.app"
contents="$app/Contents"
ditto "$work/qbt-build/qbittorrent-nox.app" "$app"
info="$contents/Info.plist"
for key in CFBundleDocumentTypes CFBundleURLTypes UTExportedTypeDeclarations NSAppleScriptEnabled; do
    plutil -remove "$key" "$info"
done
plutil -replace CFBundleIdentifier -string local.torrent.mac.engine "$info"
plutil -replace CFBundleDisplayName -string 'Bitwing Engine' "$info"
plutil -insert LSBackgroundOnly -bool YES "$info"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
[[ "$version" = 5.3.1 ]]

# Ship only the four runtime frameworks and plugins used by the headless build.
for name in QtCore QtNetwork QtSql QtXml; do
    source="$work/qt/lib/$name.framework/Versions/A"
    target="$contents/Frameworks/$name.framework"
    mkdir -p "$target/Versions/A/Resources"
    xcrun lipo "$source/$name" -thin arm64 -output "$target/Versions/A/$name"
    cp "$source/Resources/"*.plist "$target/Versions/A/Resources/"
    if [[ -f "$source/Resources/PrivacyInfo.xcprivacy" ]]; then
        cp "$source/Resources/PrivacyInfo.xcprivacy" "$target/Versions/A/Resources/"
    fi
    ln -s A "$target/Versions/Current"
    ln -s Versions/Current/Resources "$target/Resources"
    ln -s "Versions/Current/$name" "$target/$name"
    codesign --force --sign - --timestamp=none "$target"
done
for plugin in networkinformation/libqapplenetworkinformation sqldrivers/libqsqlite tls/libqcertonlybackend tls/libqsecuretransportbackend; do
    target="$contents/PlugIns/$plugin.dylib"
    mkdir -p "$(dirname "$target")"
    xcrun lipo "$work/qt/plugins/$plugin.dylib" -thin arm64 -output "$target"
    codesign --force --sign - --timestamp=none "$target"
done

licenses="$contents/Resources/Licenses"
mkdir -p "$licenses"
cp "$work/qbittorrent/"{AUTHORS,COPYING*} "$work/boost_1_91_0/LICENSE_1_0.txt" "$licenses/"
cp Scripts/Engine/managed.patch "$licenses/Bitwing-changes.patch"
cp "$work/openssl-3.5.10/LICENSE.txt" "$licenses/OpenSSL.txt"
lt="$work/libtorrent-rasterbar-2.1.3"
cat "$lt/"{LICENSE,COPYING} > "$licenses/libtorrent.txt"
(cd "$lt" && find deps -type f -iname 'LICENSE*' -exec sh -c 'echo "$1"; cat "$1"; echo' _ {} \;) >> "$licenses/libtorrent.txt"
third="$work/qbittorrent/src/base/3rdparty"
{ head -6 "$third/expected.hpp"; head -6 "$third/luabridge/LuaBridge/LuaBridge.h"; tail -26 "$third/lua/include/lua/lua.h"; } > "$licenses/ThirdParty.txt"
tar -xf "$work/downloads/qtbase-everywhere-src-6.10.3.tar.xz" -C "$licenses" --strip-components=1 qtbase-everywhere-src-6.10.3/LICENSES
cp "$work/qt/sbom/"{qtbase,qttranslations}-6.10.3.spdx "$licenses/"
exe="$contents/MacOS/qbittorrent-nox"
xcrun strip -S "$exe"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if LC_ALL=C grep -raFl "$HOME/" "$app"; then echo "Found a build path in the engine" >&2; exit 1; fi
"$exe" --profile="$stage/check" --version | grep -F "$version"
archive="BitwingEngine-$version-arm64.zip"
# Repackaging identical binaries must not invalidate an existing Bitwing build.
# Use the date of the qBittorrent release commit, and keep framework symlinks.
(
    cd "$stage"
    export TZ=UTC LC_ALL=C
    find qbittorrent-nox.app -exec touch -ht 202611240126.04 {} +
    find qbittorrent-nox.app -print | sort | /usr/bin/zip -q -X -y "$archive" -@
)
mv "$stage/$archive" "$output/$archive"
# Publish only the build recipe and sources, without local account metadata.
COPYFILE_DISABLE=1 tar --format=ustar --uid 0 --gid 0 --uname root --gname wheel \
    -cf "$output/BitwingEngine-source.tar" LICENSE THIRD_PARTY_NOTICES.md \
    Scripts/Engine/{README.md,build.sh,download.sh,managed.patch,package.sh} \
    -C "$work/downloads" boost_1_91_0.tar.bz2 libtorrent-rasterbar-2.1.3.tar.gz \
    openssl-3.5.10.tar.gz qbittorrent-5.3.1.tar.gz qtbase-everywhere-src-6.10.3.tar.xz \
    qttranslations-everywhere-src-6.10.3.tar.xz
(cd "$output" && shasum -a 256 "$archive" BitwingEngine-source.tar > BitwingEngine.sha256)
echo "Prepared $archive and BitwingEngine-source.tar"
