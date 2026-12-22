# TickerBar

A native macOS 14+ menu bar app built with AppKit and SwiftUI. Starts with Monero (XMR), quoted in USD. No dependencies or API keys.

Click any price → Settings to add multiple crypto or stock symbols. Crypto symbols are base symbols such as XMR, BTC, or ETH; stock symbols follow Yahoo Finance (AAPL, MSFT, BRK-B, etc.). One symbol appears at a time, rotating every three seconds with a GPU-accelerated in-place dissolve and subtle scale (no vertical movement). Reduce Motion disables the transition. The menu bar reserves the width of the widest single entry to avoid shifting nearby items. Prices omit currency symbols and use three significant figures, with K/M/B/T suffixes for large values. macOS may hide items if the menu bar is full.

Fetch Icon tries the cryptocurrency-icons collection for crypto and Financial Modeling Prep's public symbol images for stocks. Choose PNG accepts custom images. Monochrome processes any chosen or downloaded image locally: it preserves single-color transparent silhouettes and separates foreground tones from filled backgrounds. Invert swaps the foreground selection for multitone images. Complex artwork can still need a custom PNG. Logo size adjusts independently from 8 to 22 points with −/+ controls. Use Ticker removes the icon. Icons and symbols persist locally in UserDefaults.

Quotes refresh every 60 seconds and after wake. Click a price to see its source timestamp. Failed refreshes retain the last price with an exclamation mark. Prices use Yahoo Finance's unofficial chart endpoint, which may change or throttle requests. Stocks may have delayed quotes and show the most recent regular-market quote outside trading hours. The quote currency is supplied by Yahoo; crypto uses USD.

Open at login is optional and uses macOS ServiceManagement. Install the app in `/Applications` before enabling it.

## Build

```sh
./build-app.sh
open dist/TickerBar.app
```

By default `build-app.sh` creates a locally ad-hoc signed app (`SIGN_IDENTITY=-`). To build a `.pkg` installer that installs `TickerBar.app` into `/Applications`:

```sh
./build-pkg.sh
```

Tests: `swift test`.

## Signed & Notarized Release

To distribute outside the Mac App Store without Gatekeeper warnings:

```sh
VERSION=1.0 SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" INSTALLER_IDENTITY="Developer ID Installer: Your Name (TEAMID)" NOTARY_PROFILE="tickerbar-notary" ./build-pkg.sh
```

- `Developer ID Application` signs the `.app` with Hardened Runtime and a secure timestamp.
- `Developer ID Installer` signs the `.pkg` installer.
- `NOTARY_PROFILE` submits the `.pkg` to Apple's notary service via `xcrun notarytool` and staples the ticket.

Create a notary profile once with:

```sh
xcrun notarytool store-credentials "tickerbar-notary" --apple-id "you@example.com" --team-id "TEAMID" --password "app-specific-password"
```

## Sources

- https://finance.yahoo.com/quote/XMR-USD/
- https://github.com/spothq/cryptocurrency-icons (CC0 icon collection)
- https://financialmodelingprep.com/image-stock/AAPL.png (company logos belong to their owners)
