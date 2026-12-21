#!/bin/bash
set -euo pipefail

[[ "$(uname -m)" == arm64 ]] || { echo "Use an Apple silicon Mac." >&2; exit 1; }
scripts="$PWD/Scripts/Engine"
work="$PWD/.build/engine"
archives="$work/downloads"
prefix="$work/install/usr"
qt="$work/qt"
jobs="${ENGINE_JOBS:-6}"
export MACOSX_DEPLOYMENT_TARGET=26.0
export PATH="$work/cmake/data/bin:$work/ninja-1.13.0.data/scripts:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$prefix" "$work/qt"
cd "$work"
if [[ ! -f "$prefix/lib/libssl.a" ]]; then
    tar -xf "$archives/openssl-3.5.10.tar.gz"
    (
        cd openssl-3.5.10
        ./Configure darwin64-arm64-cc no-shared no-tests no-dso --prefix=/usr --openssldir=/etc/ssl
        make -j "$jobs" build_libs
        make install_dev DESTDIR="$work/install"
    )
fi

if [[ ! -x "$work/cmake/data/bin/cmake" ]]; then
    unzip -qo "$archives/cmake.whl" 'cmake/data/*'
fi
unzip -qo "$archives/ninja.whl" 'ninja-1.13.0.data/scripts/ninja'
if [[ ! -f boost_1_91_0/boost/version.hpp ]]; then
    tar -xf "$archives/boost_1_91_0.tar.bz2" boost_1_91_0/boost boost_1_91_0/LICENSE_1_0.txt
fi
flags=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64
    "-DCMAKE_INSTALL_PREFIX=$prefix" "-DCMAKE_PREFIX_PATH=$prefix;$qt" "-DOPENSSL_ROOT_DIR=$prefix"
    -DOPENSSL_USE_STATIC_LIBS=ON -DBoost_NO_BOOST_CMAKE=ON "-DBOOST_ROOT=$work/boost_1_91_0"
    -DCMAKE_POLICY_DEFAULT_CMP0167=OLD "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$work=."
    "-DCMAKE_C_FLAGS=-ffile-prefix-map=$work=.")
if [[ ! -f libtorrent-rasterbar-2.1.3/CMakeLists.txt ]]; then
    tar -xf "$archives/libtorrent-rasterbar-2.1.3.tar.gz"
fi
cmake -S libtorrent-rasterbar-2.1.3 -B lt-build "${flags[@]}" \
    -DBUILD_SHARED_LIBS=OFF -DCMAKE_CXX_STANDARD=20 -Ddeprecated-functions=OFF
cmake --build lt-build -j "$jobs"
cmake --install lt-build

if [[ ! -f qt/ready ]]; then
    for part in base translations tools; do
        tar -xf "$archives/qt$part.7z" -C qt
    done
    touch qt/ready
fi
if [[ ! -f qbittorrent/CMakeLists.txt ]]; then
    mkdir -p qbittorrent
    tar -xf "$archives/qbittorrent-5.3.1.tar.gz" -C qbittorrent --strip-components=1
fi
tar -xOf "$archives/qbittorrent-5.3.1.tar.gz" '*/src/app/main.cpp' > main.cpp
patch -s -o managed.cpp main.cpp < "$scripts/managed.patch"
if ! cmp -s managed.cpp qbittorrent/src/app/main.cpp; then
    cp managed.cpp qbittorrent/src/app/main.cpp
fi
cmake -S qbittorrent -B qbt-build "${flags[@]}" -DGUI=OFF -DWEBUI=ON \
    -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON -DCMAKE_INSTALL_RPATH=@executable_path/../Frameworks
cmake --build qbt-build -j "$jobs"
