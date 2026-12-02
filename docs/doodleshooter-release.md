# Doodle Shooter release builds

The [release workflow](https://github.com/albertolicea00/doodleshooter-port/blob/main/.github/workflows/release.yml) builds from the tagged source with Godot 4.6.3. Ubuntu produces the Windows ZIP and signed Android APK. macOS produces the universal DMG. Both runners upload directly to GitHub Releases.

## Build all platforms from a tag

1. Use the version bump target in `doodleshooter-port` and commit the new version. Create and push a `vX.Y.Z` tag that matches the version in that commit. The tagged commit must include the release workflow for a tag push to trigger it.
2. The workflow finds the release for that tag or creates a draft with generated notes. It builds and attaches any missing assets for all three platforms.
3. Review the run summary and the attached files. Publish the draft from GitHub Releases when ready.

| Platform | Asset |
| --- | --- |
| Windows | `doodleshooter-port-v<version>-<code>-release.exe.zip` |
| Android | `doodleshooter-port-v<version>-<code>-release.apk` |
| macOS | `doodleshooter-port-v<version>-<code>-release.dmg` |

## Build manually

Open **Actions → Build release assets → Run workflow** in `doodleshooter-port`. Select `main`, enter an existing Git tag, and choose `all`, `windows`, `android`, or `macos`. The workflow uses the build instructions from `main` and the game source from the tag. It skips an already uploaded asset with the expected name.

```sh
gh workflow run release.yml --repo albertolicea00/doodleshooter-port --ref main -f tag=v2.0.3 -f targets=macos
gh run list --repo albertolicea00/doodleshooter-port --workflow release.yml --limit 1
```

## One-time Android signing setup

From the root of `doodleshooter-port`, set these secrets using the existing release keystore and matching Java properties file. Set `storeFile=release.jks` in the properties. Keep both files outside Git and reuse the same signing key for Android updates.

```sh
base64 < keys/release.jks | gh secret set ANDROID_RELEASE_KEYSTORE_B64 --repo albertolicea00/doodleshooter-port
base64 < keys/release.properties | gh secret set ANDROID_RELEASE_PROPERTIES_B64 --repo albertolicea00/doodleshooter-port
```

The runner decodes the files for the Android signing step and removes them when that step exits. The [Colab build script](../scripts/utils/colab-godot-build.sh) uses a debug keystore. The release workflow uses `make android-release` and the distribution key.

## Verification

The workflow checks the Windows executable header and ZIP integrity, the APK signature and version metadata, and the DMG checksum, app signature, and executable architectures. It compares the server-reported SHA-256 digest of each new attachment against the build output. The macOS app is ad hoc signed and has no notarization. These checks cover the packages. Runtime behavior requires a device test.

The [Windows and Android run](https://github.com/albertolicea00/port-kb/actions/runs/46184177525) and [macOS run](https://github.com/albertolicea00/port-kb/actions/runs/46185613563) built the v2.0.3 artifacts before the repository migration. GitHub Actions copied the six assets for v2.0.2 and v2.0.3 to the new [release pages](https://github.com/albertolicea00/doodleshooter-port/releases) and verified their SHA-256 digests against the originals.
