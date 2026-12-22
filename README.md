<p align="center">
  <img src="Docs/Bitwing.png" width="104" height="104" alt="">
</p>

<h1 align="center">Bitwing — Native macOS Torrent Client & qBittorrent GUI</h1>

<p align="center">
  Manage downloads on your Mac, NAS or server in one window.
</p>

<p align="center">
  <a href="https://github.com/alexprowars/Bitwing/releases">Releases</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="README.ru.md" lang="ru">Русский</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/transfers-dark.png">
  <img src="Docs/Screenshots/transfers-light.png" width="100%" alt="Bitwing showing the torrent queue and individual file priorities for a 4K footage collection">
</picture>

Bitwing is a qBittorrent client for macOS built with SwiftUI and AppKit. The interface is available in English and Russian. You can download locally, manage a remote server or do both at once.

- [**Torrent client for Apple Silicon**](#download-on-this-mac) — Run a private qBittorrent engine on your Mac without installing qBittorrent separately.
- [**Remote torrent manager for NAS devices and servers**](#connect-to-a-remote-server) — Add torrents from your Mac. Your server keeps downloading and seeding while your Mac sleeps.

## Highlights

- **Manage multiple servers.** Switch between profiles or choose **All Servers** to see every transfer in one list.
- **Choose what to download.** Drag in one or more `.torrent` files or open a magnet link. Pick a server, check free space, and set file priorities before starting.
- **Organize the queue.** Move torrents up or down, set speed and seeding limits, and apply categories or tags in bulk.
- **Find new torrents.** Search with your server’s plugins or set up RSS rules for automatic downloads.
- **Check the menu bar.** See live speeds and time remaining without opening the main window. Turn on notifications to know when downloads finish.
- **Save files to your Mac.** Select finished files in the **Content** tab and choose **Save to Mac…** (qBittorrent 5.3.1+).

| Select files and set priorities | Monitor transfer speeds |
| :---: | :---: |
| [![Add Torrent with selected audio files and folders](Docs/Screenshots/add-torrent.png)](Docs/Screenshots/add-torrent.png) | [![Statistics showing download and upload speeds over 15 minutes](Docs/Screenshots/statistics.png)](Docs/Screenshots/statistics.png) |

## Get started

You’ll need an Apple silicon Mac running **macOS Tahoe 26 or later**. To use Bitwing as a qBittorrent remote GUI, you’ll also need **qBittorrent 5.2+** on the server.

### Install from a DMG

Download the disk image from [GitHub Releases](https://github.com/alexprowars/Bitwing/releases). Each release includes a SHA-256 checksum. Open the image, drag Bitwing to **Applications**, eject the image and open the installed copy.

The app is signed ad hoc and has no Apple notarization. If macOS cannot verify the developer, first confirm you trust the download. After the first launch attempt, go to **System Settings → Privacy & Security → Open Anyway**. See [Apple’s guidance](https://support.apple.com/en-us/102445).

Use **Bitwing → Check for Updates…** to check for a new release. Sparkle verifies the update feed and disk image. You can enable automatic checks in **Settings → General**.

### Download on this Mac

In **New Connection**, select **This Mac**, choose a download folder and click **Create**. On first use Bitwing downloads its separate ARM64 build of `qbittorrent-nox`, verifies it and starts it in the background. Each local profile has its own queue and settings under `~/Library/Application Support/Bitwing/Local/Profiles/`. An existing qBittorrent app keeps its own data.

The management API requires a key and listens only on `127.0.0.1`. Torrent traffic uses your Mac’s network connection.

Closing the window or switching to a NAS leaves downloads running. Quitting Bitwing stops its local engines. **Start with Bitwing** starts that profile at launch even when another server is selected.

Forgetting a local profile stops its engine and removes the connection. The downloaded files and queue data stay on disk. Creating another profile starts a new queue.

### Connect to a remote server

Bitwing works as a qBittorrent Web UI alternative on your Mac. Keep the Web UI enabled on the server so Bitwing can access qBittorrent’s Web API.

1. Paste your HTTPS URL into **Host**. Include any reverse proxy path, as in `https://nas.example.org/qbt/`. Leave off `/api/v2`.
2. Enter your **API key** or use your qBittorrent username and password. Click **Connect**. Bitwing stores your credentials in macOS Keychain.
3. Press **⌘N** to add a torrent or **⇧⌘,** to connect another server.

### Organize movies and shows for Jellyfin

Bitwing’s Jellyfin media file organizer uses TMDB metadata to suggest names for movies, episodes, matching subtitles and folders. You review the changes before Bitwing applies them in qBittorrent. Bitwing doesn’t connect to your Jellyfin server.

In **Settings → General → Movies and TV shows**, enter a [TMDB API Read Access Token](https://www.themoviedb.org/settings/api). Bitwing verifies it and stores it in macOS Keychain. The assistant sends proposed titles or IDs to TMDB.

**Metadata language** defaults to **Same as app**. Choose **Russian** or **English** to use that language for search results, descriptions and file names independently of the interface. When the original language differs from the metadata language, Bitwing includes the original movie or series title in parentheses.

By default, Bitwing creates a folder for each movie. Turn off **Create a separate folder for each movie** to place movies and matching subtitles directly in the download directory. TV shows keep their series and season folders.

Enable **Add TMDB IDs to seasons and episodes** to include the season ID in the season folder and the episode ID in video and matching subtitle names. This is off by default. Files covering multiple episodes keep their range without a single episode ID.

Choose **Continue · TMDB** after selecting files. Search by title or enter an ID such as `#157336`. Check the series, season and episode assignments, adjust them individually or by folder, then review the proposed paths. The checkboxes in the assistant control renaming only. You can also add the torrent without renaming.

Bitwing adds transfers that need renaming in the stopped state. It checks the server’s file list, applies the reviewed paths, and verifies them before requesting the chosen start mode.

If an operation is interrupted or you added a magnet without a preview, select the server, right-click the transfer and choose **Organize with TMDB…**. This uses the current file list and preserves the transfer’s running or stopped state.

This product uses the TMDB API but is not endorsed or certified by TMDB.

## Build from source

With Xcode installed, run these commands from the project directory.

```sh
make app
open build/Bitwing.app
```

Run `make test` to test against simulated server responses. To use [your own headless build of qBittorrent](Scripts/Engine/README.md), run `make engine` before `make app` and keep the ZIP next to the app.

Local builds include the desktop widget, which needs a shared App Group and an Apple Development signing identity. The ad hoc DMG omits the widget. See the [packaging guide](Scripts/Release/README.md) for build and signing details.

## License

Bitwing’s code is licensed under the [GNU General Public License, version 3 or later](LICENSE) (`GPL-3.0-or-later`). The separate qBittorrent engine, Sparkle and other third-party components retain [their own licenses](THIRD_PARTY_NOTICES.md).
