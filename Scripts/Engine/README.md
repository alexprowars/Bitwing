# Bitwing local engine

Use an Apple silicon Mac with Xcode 27. Run `make engine` from the repository root to build qBittorrent 5.3.1 with the Web API enabled and the Qt GUI disabled. The scripts use private build directories in `.build/engine`. They do not install dependencies globally.

- [download.sh](download.sh) checks SHA-256 for the upstream release commit, Qt 6.10.3, OpenSSL 3.5.10, Boost 1.91.0, libtorrent 2.1.3, CMake and Ninja.
- [build.sh](build.sh) compiles OpenSSL, libtorrent and qBittorrent for arm64. Qt comes from the official macOS SDK. The [Bitwing patch](managed.patch) dated December 21, 2026 enforces authenticated loopback access on startup and requests a clean shutdown if the parent process disappears.
- [package.sh](package.sh) prepares a background app with its own bundle identifier, removes document and magnet URL registrations, embeds the required Qt frameworks and plugins and signs the bundle ad hoc.

The ZIP in `build/` is the runtime download. Bitwing checks the ZIP size and SHA-256, extracts into a private staging directory, checks the executable SHA-256 and verifies the whole code signature before installing. The app verifies the installed engine again at startup. The versioned release URL and checksums are bound to the Bitwing build. A fork that publishes releases needs to change the GitHub repository in `EnginePackage.swift` as well as the Sparkle feed.

## Local verification

Run `make test-engine` to test a real local queue with DHT, local peer discovery and router port mapping disabled. Run `make app` after building the engine to try the UI before publication. Keep the matching ZIP beside the development app. A development build made without an engine package can use the checksum-pinned [upstream CI artifact](https://github.com/qbittorrent/qBittorrent/actions/runs/45357805894) via nightly.link while it remains available. GitHub expires CI artifacts. Rebuild with `make engine app` if it is unavailable. Distribution builds use only the Bitwing release package.

## Sources and licenses

The Bitwing build scripts and the changes in [managed.patch](managed.patch) are licensed under [GPL-3.0-or-later](../../LICENSE). The patch retains qBittorrent’s OpenSSL linking exception. See the [third-party notices](../../THIRD_PARTY_NOTICES.md) for the licenses of the engine and its dependencies.

Distribute `BitwingEngine-source.tar` and `BitwingEngine.sha256` alongside the exact runtime ZIP. The source tar contains the build scripts, qBittorrent, Boost, libtorrent with its bundled dependencies, OpenSSL, Qt Base and Qt Translations. The runtime includes project notices, licenses and Qt component information in `Contents/Resources/Licenses`. See [qBittorrent licensing](https://github.com/qbittorrent/qBittorrent/blob/release-5.3.1/COPYING) and the component license files.

To rebuild from the source tar in a new directory, unpack it and run these commands with Xcode selected. The first script verifies the provided sources and downloads the pinned build tools and Qt SDK archives.

```sh
mkdir -p .build/engine/downloads
mv boost_*.tar.bz2 libtorrent-*.tar.gz openssl-*.tar.gz qbittorrent-*.tar.gz qt*-src-*.tar.xz .build/engine/downloads/
bash Scripts/Engine/download.sh
bash Scripts/Engine/build.sh
bash Scripts/Engine/package.sh
```

When changing dependencies, use a fresh build directory. Review the Qt runtime files, qBittorrent INI section names and migration version, update the engine version in the app and packaging scripts and repeat the integration test.
