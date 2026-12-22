#!/bin/zsh
set -eu
cd "${0:A:h}"

VERSION="${VERSION:-1.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

if [[ "${1:-}" != "--skip-build" ]]; then
    VERSION="$VERSION" SIGN_IDENTITY="$SIGN_IDENTITY" ./build-app.sh
fi

APP="$PWD/dist/TickerBar.app"
DMG="$PWD/dist/TickerBar-${VERSION}.dmg"

if [[ ! -d "$APP" ]]; then
    echo "Error: $APP not found. Run ./build-app.sh first." >&2
    exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/TickerBar.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "TickerBar" -srcfolder "$STAGE" -ov -format UDZO "$DMG"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    echo "Built signed DMG: $DMG"
else
    echo "Built unsigned DMG: $DMG"
fi

if [[ -n "$NOTARY_PROFILE" ]]; then
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        echo "Error: Notarization requires SIGN_IDENTITY (Developer ID Application)." >&2
        exit 1
    fi
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    echo "Notarized and stapled: $DMG"
fi
