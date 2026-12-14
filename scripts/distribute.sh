#!/bin/bash
# An explicit, separate path for an authorized Developer ID release.
# Never upload the finished release, publish its appcast, or change a repository.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${CONFIRM_DEVELOPER_ID_RELEASE:-}" == 1 ]] || {
    echo 'Developer ID release requires explicit authorization.' >&2
    exit 1
}
: "${DEVELOPER_ID_APPLICATION:?Provide the exact Developer ID Application identity}"
: "${NOTARY_PROFILE:?Provide an existing notarytool keychain profile name}"
: "${VERSION:?Provide the release version}"
: "${PREVIOUS_BUILD:?Provide the latest released build number, or zero for the first release}"
[[ "$DEVELOPER_ID_APPLICATION" == "Developer ID Application: "* ]] || exit 1
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ && "$PREVIOUS_BUILD" =~ ^(0|[1-9][0-9]*)$ ]] || exit 1
[[ "${UPDATE_MODE:-off}" != local ]] || { echo "A local updater is for tests only." >&2; exit 1; }
if [[ -z "${BUILD:-}" ]]; then
    [[ "$(git rev-parse --is-shallow-repository)" == false ]] || {
        echo 'A shallow checkout needs an explicit BUILD number.' >&2
        exit 1
    }
    BUILD=$(git rev-list --count HEAD)
fi
[[ "$BUILD" =~ ^[1-9][0-9]*$ && "$BUILD" -gt "$PREVIOUS_BUILD" ]] || {
    echo 'The release build number must increase.' >&2
    exit 1
}
out="${OUTPUT_DIR:-output}/developer-id-$VERSION-$BUILD"
mkdir -p "$(dirname "$out")"
[[ ! -e "$out" ]] || { echo "Release already exists: $out" >&2; exit 1; }
stage=$(mktemp -d "$(dirname "$out")/.release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
exports="$stage/export"
mkdir "$exports"
base="$exports/TuneMender-$VERSION"
app="$exports/TuneMender.app"

notarize() {
    local target=$1 result="$stage/$2.json"
    xcrun notarytool submit "$target" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$result"
    if [[ "$(plutil -extract status raw "$result")" != Accepted ]]; then
        echo "Apple rejected the submission. Use notarytool log with this submission ID:" >&2
        plutil -extract id raw "$result" >&2
        exit 1
    fi
}

export VERSION BUILD
OUT="$exports" CONFIG=release STANDALONE=1 ./scripts/build-app.sh
./scripts/third-party-sources.sh "$base-third-party-sources.zip"
./scripts/sign-app.sh "$app" developer-id
./scripts/check-visual-engines.sh "$app"
./scripts/check-ffmpeg.sh "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == io.github.jbdemonte.tunemender ]]
# Zip only for the notary service. The distributed ZIP must contain the ticket.
ditto -c -k --keepParent "$app" "$stage/submission.zip"
notarize "$stage/submission.zip" application
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict --verbose=2 "$app"
spctl --assess --type execute --verbose=4 "$app"
ditto -c -k --keepParent "$app" "$base.zip"
ditto -x -k "$base.zip" "$stage/check"
codesign --verify --deep --strict "$stage/check/TuneMender.app"
xcrun stapler validate "$stage/check/TuneMender.app"

mkdir "$stage/image"
ditto "$app" "$stage/image/TuneMender.app"
ln -s /Applications "$stage/image/Applications"
hdiutil create -quiet -volname TuneMender -format UDZO -srcfolder "$stage/image" "$base.dmg"
codesign --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$base.dmg"
notarize "$base.dmg" image
xcrun stapler staple "$base.dmg"
xcrun stapler validate "$base.dmg"
codesign --verify --strict "$base.dmg"
spctl --assess --type open --context context:primary-signature --verbose=4 "$base.dmg"
hdiutil verify "$base.dmg"
(cd "$exports" && shasum -a 256 ./*.zip ./*.dmg > SHA256SUMS)
mv "$exports" "$out"
echo "Verified local artifacts: $out"
