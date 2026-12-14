#!/bin/bash
# SPDX-License-Identifier: MIT
# Sign every nested executable before its container. Never use --deep to sign.
set -euo pipefail
app=$1
case "${2:-ad-hoc}" in
    ad-hoc) flags=(--force --sign -) ;;
    developer-id)
        [[ "${CONFIRM_DEVELOPER_ID_RELEASE:-}" == 1 &&
           "${DEVELOPER_ID_APPLICATION:-}" == "Developer ID Application: "* ]] || {
            echo 'A Developer ID Application identity and explicit release authorization are required.' >&2
            exit 1
        }
        flags=(--force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION") ;;
    *) echo "Unknown signing mode" >&2; exit 1 ;;
esac
sign() {
    codesign "${flags[@]}" "$1"
    codesign --verify --strict "$1"
}
frameworks="$app/Contents/Frameworks"
sparkle="$frameworks/Sparkle.framework"
if [[ -d "$sparkle" ]]; then
    version="$sparkle/Versions/B"
    sign "$version/XPCServices/Downloader.xpc"
    sign "$version/XPCServices/Installer.xpc"
    sign "$version/Autoupdate"
    sign "$version/Updater.app"
    sign "$sparkle"
fi
shopt -s nullglob
for binary in "$frameworks"/*.dylib "$app"/Contents/Helpers/*; do sign "$binary"; done
sign "$app"
codesign --verify --deep --strict "$app"
