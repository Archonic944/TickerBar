#!/bin/zsh
set -eu
cd "${0:A:h}"

VERSION="${VERSION:-1.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
INSTALLER_IDENTITY="${INSTALLER_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

if [[ "${1:-}" != "--skip-build" ]]; then
    VERSION="$VERSION" SIGN_IDENTITY="$SIGN_IDENTITY" ./build-app.sh
fi

APP="$PWD/dist/TickerBar.app"
PKG="$PWD/dist/TickerBar-${VERSION}.pkg"

if [[ ! -d "$APP" ]]; then
    echo "Error: $APP not found. Run ./build-app.sh first." >&2
    exit 1
fi

STAGE="$(mktemp -d)"
PLIST_TMP="$(mktemp)"
COMPONENT_PKG="$STAGE/TickerBar-component.pkg"
trap 'rm -rf "$STAGE" "$PLIST_TMP"' EXIT

# Stage TickerBar.app alone so pkgbuild never analyzes other artifacts in dist/.
mkdir -p "$STAGE/root"
ditto "$APP" "$STAGE/root/TickerBar.app"

# Disable bundle relocation so the installer always places TickerBar.app in /Applications.
pkgbuild --analyze --root "$STAGE/root" "$PLIST_TMP" >/dev/null
/usr/bin/plutil -replace 0.BundleIsRelocatable -bool false "$PLIST_TMP"

rm -f "$PKG"
pkgbuild --root "$STAGE/root" --component-plist "$PLIST_TMP" --install-location /Applications --identifier com.gabriel.tickerbar.pkg --version "$VERSION" "$COMPONENT_PKG"

if [[ -n "$INSTALLER_IDENTITY" ]]; then
    productbuild --package "$COMPONENT_PKG" --sign "$INSTALLER_IDENTITY" --timestamp "$PKG"
    echo "Built signed installer: $PKG"
else
    productbuild --package "$COMPONENT_PKG" "$PKG"
    echo "Built UNSIGNED installer: $PKG"
    echo "Note: For public distribution, set INSTALLER_IDENTITY to a 'Developer ID Installer' certificate."
fi

if [[ -n "$NOTARY_PROFILE" ]]; then
    if [[ -z "$INSTALLER_IDENTITY" || "$SIGN_IDENTITY" == "-" ]]; then
        echo "Error: Notarization requires both SIGN_IDENTITY (Developer ID Application) and INSTALLER_IDENTITY (Developer ID Installer)." >&2
        exit 1
    fi
    xcrun notarytool submit "$PKG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$PKG"
    echo "Notarized and stapled: $PKG"
fi
