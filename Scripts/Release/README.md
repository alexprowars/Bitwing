# Packaging Bitwing

Use an Apple silicon Mac with Xcode 27 and Python 3.11 or newer. The deployment target is macOS 26. Run commands from the repository root.

| Command | Output |
| --- | --- |
| `make test` | Tests with simulated servers |
| `make engine` | Separate ARM64 qBittorrent server, corresponding source archive and checksums |
| `make test-engine` | Builds the engine and exercises it with a temporary local profile |
| `make app` | Local development app with Share and WidgetKit extensions. No Sparkle or Python dependency |
| `make dmg` | Ad hoc app with Sparkle and the Share extension, packaged as `build/Bitwing-<version>-arm64.dmg` with a SHA-256 file |
| `make release` | Builds the DMG and signs the update. The release assets are in `build/releases/v<version>/` |

These commands do not upload files. The first DMG build downloads the pinned Sparkle release and Python wheels into `.build/distribution` and builds the [separate local engine](../Engine/README.md). The app in the DMG has no Developer ID signature or Apple notarization. The widget needs a team-specific container to receive data and is omitted from this build.

## Signing updates

[Sparkle](https://sparkle-project.org/documentation/publishing/) signs the disk image and the XML feed separately from macOS code signing. The public key and feed URL are in [Updates.plist](Updates.plist). The matching private key is in the maintainer’s login Keychain under the account `local.torrent.mac.bitwing`. Keep a secure backup outside the repository. Never paste the private key into a project file, a command line or a build log.

For a fork, set your own bundle identifiers, feed URL and signing key before distributing a build. After `make dmg`, use the Sparkle tool in `.build/distribution/Sparkle/bin/generate_keys` with a new `--account`. Update the account in [appcast.sh](appcast.sh) and the repository guard in the workflow. Existing installations verify the key embedded in their original app.

## Preparing a release

1. Increase both `CFBundleShortVersionString` and the integer `CFBundleVersion` in [Info.plist](../../Resources/Info.plist). Sparkle compares the integer build number.
2. Run `make test` and `make release`. The scripts mount the image read-only, verify the app and framework, then check the signed feed, URL, build, architecture and DMG signature.
3. On a separate Mac, test a clean installation and an upgrade over the previous release. Check the user’s first-launch experience, Keychain access and **Check for Updates…**.
4. Attach the matching DMG, its `.sha256` file, `appcast.xml`, `BitwingEngine-5.3.1-arm64.zip`, `BitwingEngine-source.tar` and `BitwingEngine.sha256` to the same GitHub release tagged `v<version>`. Keep the filenames and signed bytes unchanged. The installed app checks the engine against hashes inside the DMG. Keep earlier release assets available to clients on older versions.

## GitHub Actions

The [workflow](../../.github/workflows/release.yml) runs tests and packages a DMG on manual dispatch or a version tag. Manual runs only produce a workflow artifact.

For tags in the upstream repository, the optional Actions secret `SPARKLE_PRIVATE_KEY` enables signing and creation of a **draft** release. The secret must contain the matching Sparkle key in its exported base64 form. Only the signing step receives it. Protect release tags and review workflow changes before enabling this option.

To keep the key on your Mac, leave this secret unset. Download the workflow artifact, extract the DMG, checksum and three engine files to `build/` in a checkout of the matching tag, and run `bash Scripts/Release/tools.sh` followed by `bash Scripts/Release/appcast.sh`. This signs the exact artifact without rebuilding it.
