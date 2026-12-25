# TickerBar

**A native macOS 14+ app that displays 1+ stock/crypto prices on your menu bar.**

Stock/crypto prices cycle at a configurable speed, and are auto-refreshed from Yahoo Finance.

<img width="430" height="85" alt="Recording of TickerBar in action" src="https://github.com/user-attachments/assets/53a1f45a-4f01-4731-a176-f9f497e918fb" />


## Features

- Supports any stock or cryptocurrency available on Yahoo Finance
- Icons auto-fetched, and (optionally) processed to make a monochrome, transparent silhouette
- Compact design; K/M/B/T instead of zeroes, 3 sig. figures by default, currency sign omitted, because you already have enough on your menu bar :)
- A nice little scale + dissolve animation for cycling tickers
- Optional "Open at login" setting (make sure the app is installed in Applications)

## Settings

- Refresh: Price data refresh rate
- Cycle: Ticker cycle speed (visual)
- Monochrome: Processes the company/coin's icon to create a monochrome, transparent silhouette
- Logo size: set a different scale for each company/coin's icon
- Use PNG: Use a custom PNG icon for a stock/crypto
- Sig figs: How many significant figures are shown (e.g. 120 vs. 127 vs. 127.5)
- Use ticker: Uses the ticker symbol instead of an icon
- Show % change: Whether to show the % change in green/red next to the price
- Since when: (For Show % change) What period of time to calculate % change from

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

## Sources

- https://finance.yahoo.com/quote/XMR-USD/
- https://github.com/spothq/cryptocurrency-icons (CC0 icon collection)
- https://financialmodelingprep.com/image-stock/AAPL.png (company logos belong to their owners)
