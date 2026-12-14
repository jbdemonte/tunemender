# Distribution and update checks

## Local development

Ordinary `make build` and `make release` builds keep their ad hoc signatures.
With no update configuration the executable has no Sparkle dependency, update
menu or scheduled checks. Building the app in that configuration requires no
Sparkle download. The bundle ID remains `io.github.jbdemonte.tunemender`.
Nothing here changes repository visibility or publishes a release.

A configured build uses [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0).
The framework and tools come from the upstream binary archive. The build
verifies the SHA-256 digest and code signatures, preserves framework symlinks,
and includes the complete upstream licence in `Contents/Resources/licenses/Sparkle.txt`.
The corresponding source tarball goes in the companion third-party sources ZIP.
The build script pins both digests. To build without network access, set
`SPARKLE_ARCHIVES` to an absolute directory containing both archives.

| Archive | SHA-256 |
| --- | --- |
| Sparkle-2.11.0.tar.xz | 34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e |
| Sparkle-2.11.0.tar.gz | ff582ca10279673c4525a0da14ba6715f65743c7a1bfe8308c9a2a993ef0e688 |

Run `make test-updates` from a graphical macOS session. The probe creates
a private temporary directory, an ephemeral Ed25519 key, a unique bundle
identifier and a loopback HTTP server. The test app shares TuneMender's update
policy, updater delegate and launch-choice implementation. It checks startup
without a request, a missing feed, modified XML, an altered ZIP, cancellation,
a delayed install, a real restart into build 2 and survival of preferences, a
session fixture and the previous launch choice. It also signs a synthetic
GitHub Releases feed without contacting GitHub. All app builds in this test
are ad hoc. The probe never requests a signing identity or a keychain key.

To test the actual TuneMender menu against a local test server, use another
identity for preferences and another data directory. The script supplies
the suffix `.update-test` for the bundle ID. Generate a dedicated Ed25519
test key and set TEST_PUBLIC_KEY to its base64 public key only. Keep the
private key away from both the app and the HTTP document root.

    work=$(mktemp -d)
    CONFIG=debug STANDALONE=1 OUT="$work" UPDATE_MODE=local \
      UPDATE_FEED_URL=http://127.0.0.1:8080/appcast.xml \
      UPDATE_PUBLIC_KEY="$TEST_PUBLIC_KEY" ./scripts/build-app.sh
    TUNEMENDER_DATA="$work/data" "$work/TuneMender.app/Contents/MacOS/TuneMender"

**Check for Updates…** asks before contacting the configured host. The server
sees the network address and app version. A separate opt-in enables periodic
checks, normally daily. Checks and relaunch wait during playback, live mixing,
recording, transfers, imports and file edits. Sparkle shows version and release
notes and requests installation consent. Automatic installation and system
profiling are disabled. The updater requires a signed feed, matching feed
identifier and archive verification before extraction. It rejects older or
equal build numbers, incompatible macOS versions and unexpected archive hosts.
The public release channel requires HTTPS and versioned GitHub Releases URLs
in the same repository as the appcast.

## Developer ID releases

Only an explicitly authorized release should use the owner's Developer ID
identity. A release needs the exact **Developer ID Application** name and
an existing notarytool keychain profile. Keep those credentials outside the
repository. Review the build number against the last distributed build,
including externally produced releases. The default comes from Git history.
A shallow checkout needs an explicit BUILD value.

    CONFIRM_DEVELOPER_ID_RELEASE=1 \
    DEVELOPER_ID_APPLICATION="$IDENTITY" NOTARY_PROFILE="$PROFILE" \
    PREVIOUS_BUILD="$LAST_BUILD" BUILD="$NEXT_BUILD" \
    make developer-id VERSION="$VERSION"

This creates a separate `output/developer-id-VERSION-BUILD` directory. The
script signs the Sparkle XPC services, Autoupdate, Updater app and framework
when present, followed by dylibs, ffmpeg, TuneMenderVisual and the application.
It requests hardened runtime and secure timestamps and adds no broad
entitlements. It checks the helper and ffmpeg builds and deep-verifies the
finished bundle. It submits a temporary ZIP to Apple, staples and assesses
the app, builds the distributable ZIP around that app and checks an extracted
copy. It signs and notarizes the disk image separately, validates the stapled
ticket and image, and writes SHA-256 checksums. The source ZIP contains
offline rebuild and replacement instructions. To replace a library locally,
work on a duplicate and follow those instructions to ad hoc sign the result.
A modified copy no longer carries the distributor's signature or ticket.

Before distribution, test the ZIP and DMG on a clean Mac without Homebrew
and with the downloaded files' quarantine metadata intact. Check Gatekeeper,
first launch and a real upgrade. Exercise both helpers, replaceable libraries,
Metal scenes, GOOM cube, OpenGL MilkDrop, microphone and local-network
permission grant and denial. Repeat offline. Check that the existing session,
library and previous launch choice survive. Developer ID signing, Apple's
notary service and these clean-machine permission checks require the release
owner and test hardware.

## Future public update channel

Keep UPDATE_MODE unset during the private phase. After a public feed and
assets exist, authorized releases can additionally supply:

    UPDATE_MODE=public
    PUBLIC_FEED_READY=1
    UPDATE_FEED_URL=https://github.com/OWNER/RELEASES/releases/latest/download/appcast.xml
    UPDATE_PUBLIC_KEY=BASE64_PUBLIC_ED25519_KEY

Export those four values in the release build environment. A public
release-only repository can host the assets while the source stays private.
No GitHub credential belongs in the feed, app, scripts or build settings.
Follow the [Sparkle setup and signing guide](https://sparkle-project.org/documentation/)
for key generation, backup and rotation. Use an owner-readable exported
Ed25519 signing key outside the checkout for the following release step.

1. Publish the exact stapled app ZIP, DMG, checksums and matching third-party
   sources ZIP under the release tag. Verify the downloadable files and hashes.
2. Point OUTPUT_DIR at the completed release directory. Supply the previous
   build number, exact release tag and plain UTF-8 release notes. The script
   reads version, minimum system and bundle identity from the packaged app.
3. Generate and verify the signed feed locally. Review it, then publish
   `appcast.xml` as the last asset. A separate action is needed to publish.

    UPDATE_PRIVATE_KEY_FILE="$KEY_FILE" RELEASE_TAG="$TAG" \
    RELEASE_NOTES="$NOTES" PREVIOUS_BUILD="$LAST_BUILD" \
    make appcast VERSION="$VERSION" OUTPUT_DIR="$RELEASE_DIRECTORY"

The appcast command checks the archive signature against the app's public
key before signing the XML. Never edit signed XML or ZIP bytes. A correction
requires a new signed feed and, for a changed app, an increased build number.
See [Sparkle publishing](https://sparkle-project.org/documentation/publishing/)
and [Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
