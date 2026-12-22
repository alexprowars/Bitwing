# Bitwing licensing and third-party notices

Copyright © 2026 Bitwing contributors.

Bitwing’s original code, including TorrentKit, MediaNameParser, the app extensions and the build scripts, is distributed under the [GNU General Public License](LICENSE), version 3 or, at your option, any later version (`GPL-3.0-or-later`). Bitwing comes without warranty. The [release tag](https://github.com/alexprowars/Bitwing/releases) identifies the matching application source.

## macOS app

Release builds include [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/tree/2.11.0) for updates. Sparkle uses the [MIT license](https://github.com/sparkle-project/Sparkle/blob/2.11.0/LICENSE) and includes additional notices for bsdiff, sais-lite, Ed25519 and SUSignatureVerifier. The full upstream notices are in `Bitwing.app/Contents/Resources/Sparkle-LICENSE.txt`. Local development builds omit Sparkle.

## Local qBittorrent engine

Bitwing downloads `qbittorrent-nox` separately for local profiles. The engine runs in its own process and Bitwing communicates with it through the qBittorrent Web API.

[qBittorrent 5.3.1](https://github.com/qbittorrent/qBittorrent/blob/release-5.3.1/COPYING) licenses its source under GPL-2.0-or-later and its binary distribution under GPL-3.0-or-later. Both include the upstream OpenSSL linking exception. The exception also applies to the Bitwing changes to qBittorrent in `Scripts/Engine/managed.patch`.

The engine ZIP contains the following files under `qbittorrent-nox.app/Contents/Resources/Licenses/`.

| Component | License information | Files in the engine |
| --- | --- | --- |
| qBittorrent and the Bitwing patch | GPL terms and OpenSSL exception as described above | `AUTHORS`, `COPYING`, `COPYING.GPLv2`, `COPYING.GPLv3`, `Bitwing-changes.patch` |
| libtorrent-rasterbar 2.1.3 | BSD-3-Clause and the notices for its bundled dependencies | `libtorrent.txt` |
| Boost 1.91.0 and expected-lite | [Boost Software License 1.0](https://www.boost.org/LICENSE_1_0.txt) | `LICENSE_1_0.txt`, `ThirdParty.txt` |
| OpenSSL 3.5.10 | [Apache License 2.0](https://openssl-library.org/source/license/) | `OpenSSL.txt` |
| Qt 6.10.3 Core, Network, SQL, XML and plugins | [Qt licensing options](https://doc.qt.io/qt-6/licensing.html) include LGPL-3.0-only, GPL-2.0-only and GPL-3.0-only for these modules. Bundled libraries have their own terms. | `qtbase-6.10.3.spdx`, `LICENSES/` |
| Qt Translations 6.10.3 | BSD-3-Clause | `qttranslations-6.10.3.spdx`, `LICENSES/BSD-3-Clause.txt` |
| Lua and LuaBridge3 | MIT | `ThirdParty.txt` |

For the engine sources, patch and build scripts, download `BitwingEngine-source.tar` from the same [Bitwing release](https://github.com/alexprowars/Bitwing/releases) as the engine ZIP. `BitwingEngine.sha256` covers both archives. See `Scripts/Engine/README.md` in the source archive for rebuild instructions.

## TMDB

The optional media organizer uses The Movie Database (TMDB). The [TMDB API and logo terms](https://developer.themoviedb.org/docs/faq) apply to the service, its data and the logo in `Resources/TMDB.svg`.

This product uses the TMDB API but is not endorsed or certified by TMDB.
