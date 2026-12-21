#!/bin/bash
# Keep the entire toolchain private to the build. No Homebrew installs or sudo.
set -euo pipefail
mkdir -p .build/engine/downloads
cd .build/engine/downloads

function fetch() {
    local name="$1" digest="$2" url="$3"
    if [[ ! -s "$name" ]]; then
        curl --fail --silent --show-error --location --retry 3 --proto '=https' "$url" -o "$name.part"
        printf '%s  %s\n' "$digest" "$name.part" | shasum -a 256 -c -
        mv "$name.part" "$name"
    else
        printf '%s  %s\n' "$digest" "$name" | shasum -a 256 -c -
    fi
}

function fetch_qt() {
    fetch "qt$1.7z" "$2" \
        "https://download.qt.io/online/qtsdkrepository/mac_x64/desktop/qt6_6103/qt6_6103/qt.qt6.6103.clang_64/6.10.3-0-202603310405qt$1-MacOS-MacOS_15-Clang-MacOS-MacOS_15-X86_64-ARM64.7z"
}

fetch openssl-3.5.10.tar.gz 809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03 \
    https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz
fetch cmake.whl ad697643a00d9ba85179590a383c4f7401169b55ebf4b8b2938daf28c6bdeb6d \
    https://files.pythonhosted.org/packages/99/3b/6ed408a99709808df4014bead522e075f0e8d1100e6d886eb5bc30fee04e/cmake-3.31.10-py3-none-macosx_10_10_universal2.whl
fetch ninja.whl fa2a8bfc62e31b08f83127d1613d10821775a0eb334197154c4d6067b7068ff1 \
    https://files.pythonhosted.org/packages/3c/74/d02409ed2aa865e051b7edda22ad416a39d81a84980f544f8de717cab133/ninja-1.13.0-py3-none-macosx_10_9_universal2.whl
fetch libtorrent-rasterbar-2.1.3.tar.gz de05681acc564651211b4351af7d633a7a225587f0604611d657729dec299ae6 \
    https://github.com/arvidn/libtorrent/releases/download/v2.1.3/libtorrent-rasterbar-2.1.3.tar.gz
fetch qbittorrent-5.3.1.tar.gz 91079f2055199deb954b73ce5d82b821e00150b041e13c3f7b37648b032f0acb \
    https://codeload.github.com/qbittorrent/qBittorrent/tar.gz/f3cfbccd42dc07e7aa174b525f6d6dfd2d0595a0
fetch_qt base 998227b59cfa2c59b063bbfddeefff312d74fa99da1647544df87a14ffa4bb77
fetch_qt tools 1e2ed4fb7257caf9301c712c76e52075307c8302be2398ab60e36d56dab90f7b
fetch_qt translations 73370952c56c3b5f66f6214aa59a4a9ad80be1f5c9d39741341755dfba643b6d
fetch boost_1_91_0.tar.bz2 de5e6b0e4913395c6bdfa90537febd9028ea4c0735d2cdb0cd9b45d5f51264f5 \
    https://archives.boost.io/release/1.91.0/source/boost_1_91_0.tar.bz2
fetch qtbase-everywhere-src-6.10.3.tar.xz 383dc907816338f0cba72088a524c07458dfc69ce684ca9132fcc4fe91c24b0b \
    https://download.qt.io/archive/qt/6.10/6.10.3/submodules/qtbase-everywhere-src-6.10.3.tar.xz
fetch qttranslations-everywhere-src-6.10.3.tar.xz 52689984b114d4d34516d5d7bfb0c75857b1c3ff529921042144f09ab2de3a83 \
    https://download.qt.io/archive/qt/6.10/6.10.3/submodules/qttranslations-everywhere-src-6.10.3.tar.xz
