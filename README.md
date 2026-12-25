# TickerBar

**A native macOS 14+ app that displays 1+ stock/crypto prices on your menu bar.**
The tickers cycle at a configurable speed, and are auto-refreshed from Yahoo Finance. Percent changes are not shown.

Click any price → Settings to add multiple crypto or stock symbols, toggle optional % change (off by default, with a "Since when?" range picker from 15m to Max), adjust significant figures (default 3, uncapped), cycle speed (0.5s–1m, default 3s), and refresh interval (1s–1h, default 1m), or reset settings / clear all tickers. Crypto symbols are base symbols such as XMR, BTC, or ETH; stock symbols follow Yahoo Finance (AAPL, MSFT, BRK-B, etc.). One symbol appears at a time, rotating with a GPU-accelerated in-place dissolve and subtle scale (no vertical movement). Reduce Motion disables the transition. The menu bar reserves the width of the widest single entry to avoid shifting nearby items. Prices omit currency symbols and use compact K/M/B/T suffixes for large values. macOS may hide items if the menu bar is full.

Icons are automatically fetched when adding a symbol (and for the default XMR entry on first launch) using the cryptocurrency-icons collection for crypto and Financial Modeling Prep's public symbol images for stocks; Fetch Icon can also be triggered manually. Choose PNG accepts custom images. Monochrome processes any chosen or downloaded image locally: it preserves single-color transparent silhouettes and separates foreground tones from filled backgrounds. Invert swaps the foreground selection for multitone images. Complex artwork can still need a custom PNG. Logo size adjusts independently from 8 to 22 points with −/+ controls. Use Ticker removes the icon. Icons and symbols persist locally in UserDefaults.

Quotes refresh on your configured interval (default 1 minute) and after wake. Click a price to see its source timestamp. Failed refreshes retain the last price with an exclamation mark. Prices use Yahoo Finance's unofficial chart endpoint, which may change or throttle requests. Stocks may have delayed quotes and show the most recent regular-market quote outside trading hours. The quote currency is supplied by Yahoo; crypto uses USD.

Open at login is optional and uses macOS ServiceManagement (`SMAppService.mainApp`). Move `TickerBar.app` into `/Applications` before enabling it.

## Build

```sh
./build-app.sh
open dist/TickerBar.app
```

By default `build-app.sh` creates a locally ad-hoc signed app (`SIGN_IDENTITY=-`). To build a drag-to-Applications `.dmg`:

```sh
./build-dmg.sh
```

Tests: `swift test`.

## Signed & Notarized Release

To distribute outside the Mac App Store without Gatekeeper warnings (requires only a `Developer ID Application` certificate):

```sh
VERSION=1.0 SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE="tickerbar-notary" ./build-dmg.sh
```

- `Developer ID Application` signs both `TickerBar.app` (with Hardened Runtime and a secure timestamp) and the `.dmg`.
- `NOTARY_PROFILE` submits the `.dmg` to Apple's notary service via `xcrun notarytool` and staples the ticket.

Create a notary profile once with:

```sh
xcrun notarytool store-credentials "tickerbar-notary" --apple-id "you@example.com" --team-id "TEAMID" --password "app-specific-password"
```

## Sources

- https://finance.yahoo.com/quote/XMR-USD/
- https://github.com/spothq/cryptocurrency-icons (CC0 icon collection)
- https://financialmodelingprep.com/image-stock/AAPL.png (company logos belong to their owners)
