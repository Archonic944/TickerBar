import XCTest
import AppKit
import QuartzCore
@testable import TickerBar
final class QuoteTests: XCTestCase {
    func testQuoteAndCurrency() throws {
        let data = Data(#"{"chart":{"result":[{"meta":{"regularMarketPrice":611.7101,"currency":"USD","regularMarketTime":1792690320}}]}}"#.utf8)
        let quote = try decodeQuote(data)
        XCTAssertEqual(priceText(quote), "612")
        XCTAssertEqual(quote.regularMarketTime, 1792690320)
    }
    func testUnavailableQuote() {
        XCTAssertThrowsError(try decodeQuote(Data(#"{"chart":{"result":null}}"#.utf8)))
        XCTAssertThrowsError(try decodeQuote(Data("invalid".utf8)))
    }
    func testSmallPriceRetainsPrecision() {
        let quote = Quote(regularMarketPrice: 0.00001234, currency: "USD", regularMarketTime: 0)
        XCTAssertEqual(priceText(quote), "0.0000123")
    }
    func testSymbolsAndIndependentSettings() throws {
        let assets = [Asset(symbol: "XMR", crypto: true), Asset(symbol: "AAPL", crypto: false)]
        XCTAssertEqual(assets.map(\.query), ["XMR-USD", "AAPL"])
        XCTAssertNotEqual(assets[0].id, assets[1].id)
        XCTAssertEqual(try JSONDecoder().decode([Asset].self, from: JSONEncoder().encode(assets)), assets)
    }

    func testExistingSettingsStillDecode() throws {
        let data = Data(#"[{"id":"BB07F776-784F-46D8-9E70-ADE0DAD0CA45","symbol":"XMR","crypto":true,"monochrome":true}]"#.utf8)
        let asset = try JSONDecoder().decode([Asset].self, from: data)[0]
        XCTAssertEqual(asset.displayedIconSize, 16)
        XCTAssertTrue(asset.monochrome)
    }
    @MainActor func testRotationUsesOnlyOneEntryWidth() {
        let view = MenuBarView(frame: .zero)
        let entries = ["XMR", "BTC", "AAPL"].map { BarEntry(asset: Asset(symbol: $0), price: "123", failed: false) }
        view.entries = [entries[0]]
        let singleWidth = view.requiredWidth
        view.entries = entries
        XCTAssertEqual(view.requiredWidth, entries.map(\.width).max()!)
        XCTAssertLessThan(view.requiredWidth, singleWidth * 2)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "XMR")
        view.advance(animated: false)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "BTC")
        view.advance(animated: false)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "AAPL")
        view.advance(animated: false)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "XMR")
        view.entries = [entries[1]]
        view.advance(animated: false)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "BTC")
    }
    func testMoneroArtworkHasTransparentInterior() throws {
        var asset = Asset()
        asset.icon = try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "xmr", withExtension: "png")))
        asset.monochrome = true
        let entry = BarEntry(asset: asset, price: "$123", failed: false)
        let image = try XCTUnwrap(entry.image)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 64, y: 8)).alphaComponent, 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 64, y: 82)).alphaComponent, 0.9)
        asset.iconSize = 22
        XCTAssertEqual(BarEntry(asset: asset, price: "$123", failed: false).imageSize.height, 22)
        asset.iconSize = 100
        XCTAssertEqual(asset.displayedIconSize, 22)
        asset.iconSize = 0
        XCTAssertEqual(asset.displayedIconSize, 8)
    }

    func testGenericConversionAndInversion() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<32 { for x in 0..<32 {
            bitmap.setColor((x >= 10 && x < 22 && y >= 8 && y < 24) ? NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1) : NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1), atX: x, y: y)
        }}
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let regular = try XCTUnwrap(Monochrome.image(from: data))
        let inverted = try XCTUnwrap(Monochrome.image(from: data, inverted: true))
        let result = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(regular.tiffRepresentation)))
        let inverse = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(inverted.tiffRepresentation)))
        XCTAssertLessThan(try XCTUnwrap(result.colorAt(x: 0, y: 0)).alphaComponent, 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(result.colorAt(x: 16, y: 16)).alphaComponent, 0.9)
        XCTAssertGreaterThan(try XCTUnwrap(inverse.colorAt(x: 0, y: 0)).alphaComponent, 0.9)
        XCTAssertLessThan(try XCTUnwrap(inverse.colorAt(x: 16, y: 16)).alphaComponent, 0.1)
    }
    func testTransparentSingleColorPreservesShape() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<8 { for x in 0..<8 { bitmap.setColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: x < 4 ? 1 : 0), atX: x, y: y) }}
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let image = try XCTUnwrap(Monochrome.image(from: data))
        let result = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        XCTAssertGreaterThan(try XCTUnwrap(result.colorAt(x: 2, y: 2)).alphaComponent, 0.9)
        XCTAssertLessThan(try XCTUnwrap(result.colorAt(x: 6, y: 2)).alphaComponent, 0.1)
    }
    func testThreeSignificantFiguresAndCompactUnits() {
        for (value, expected) in [(1.2345, "1.23"), (0.1, "0.100"), (12.999, "13.0"), (999.9, "1.00K"), (61234.0, "61.2K"), (1234567.0, "1.23M")] {
            XCTAssertEqual(priceText(Quote(regularMarketPrice: value, currency: "USD", regularMarketTime: 0)), expected)
        }
    }

    func testConfigurableSignificantFigures() {
        let btc = Quote(regularMarketPrice: 46512.34, currency: "USD", regularMarketTime: 0)
        XCTAssertEqual(priceText(btc, significantDigits: 1), "50K")
        XCTAssertEqual(priceText(btc, significantDigits: 2), "47K")
        XCTAssertEqual(priceText(btc, significantDigits: 3), "46.5K")
        XCTAssertEqual(priceText(btc, significantDigits: 4), "46.51K")
        XCTAssertEqual(priceText(btc, significantDigits: 5), "46.512K")
        XCTAssertEqual(priceText(btc, significantDigits: 6), "46.5123K")
        XCTAssertEqual(priceText(btc, significantDigits: 10), "46.51234000K")

        let boundary = Quote(regularMarketPrice: 999.6, currency: "USD", regularMarketTime: 0)
        XCTAssertEqual(priceText(boundary, significantDigits: 3), "1.00K")
        XCTAssertEqual(priceText(boundary, significantDigits: 4), "999.6")
        XCTAssertEqual(priceText(Quote(regularMarketPrice: 999.96, currency: "USD", regularMarketTime: 0), significantDigits: 4), "1.000K")
    }

    func testIntervalLabels() {
        XCTAssertEqual(intervalLabel(0.5), "0.5s")
        XCTAssertEqual(intervalLabel(1.5), "1.5s")
        XCTAssertEqual(intervalLabel(3), "3s")
        XCTAssertEqual(intervalLabel(30), "30s")
        XCTAssertEqual(intervalLabel(60), "1m")
        XCTAssertEqual(intervalLabel(300), "5m")
        XCTAssertEqual(intervalLabel(3600), "1h")
    }

    func testChangePercentDecodingAndFormatting() throws {
        let withDirect = Data(#"{"chart":{"result":[{"meta":{"regularMarketPrice":389.81,"currency":"USD","regularMarketTime":1792690320,"regularMarketChangePercent":4.50706,"chartPreviousClose":300.0}}]}}"#.utf8)
        let q1 = try decodeQuote(withDirect)
        XCTAssertEqual(try XCTUnwrap(q1.changePercent(for: .oneDay)), 4.50706, accuracy: 0.0001)
        XCTAssertEqual(changePercentText(try XCTUnwrap(q1.changePercent(for: .oneDay))), "+4.5%")
        XCTAssertEqual(try XCTUnwrap(q1.changePercent(for: .oneMonth)), 29.9367, accuracy: 0.001)

        let withFallback = Data(#"{"chart":{"result":[{"meta":{"regularMarketPrice":95.0,"currency":"USD","regularMarketTime":1792690320,"chartPreviousClose":100.0}}]}}"#.utf8)
        let q2 = try decodeQuote(withFallback)
        XCTAssertEqual(try XCTUnwrap(q2.changePercent(for: .oneDay)), -5.0, accuracy: 0.0001)
        XCTAssertEqual(changePercentText(try XCTUnwrap(q2.changePercent(for: .oneDay))), "-5.0%")
        XCTAssertEqual(changePercentText(-0.02), "0.0%")
        XCTAssertEqual(changePercentText(1087.4), "+1087%")
        XCTAssertEqual(changePercentText(269954.0), "+270K%")

        let intraday = Data(#"{"chart":{"result":[{"meta":{"regularMarketPrice":110.0,"currency":"USD","regularMarketTime":10000},"timestamp":[6000,6400,9100,10000],"indicators":{"quote":[{"close":[90.0,100.0,105.0,110.0]}]}}]}}"#.utf8)
        let qHour = try decodeQuote(intraday, range: .oneHour)
        XCTAssertEqual(try XCTUnwrap(qHour.changePercent(for: .oneHour)), 10.0, accuracy: 0.001)
    }
    @MainActor func testInPlaceDissolveUsesScaleWithoutVerticalMovement() throws {
        let view = MenuBarView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        let first = Asset(symbol: "XMR")
        let second = Asset(symbol: "BTC")
        view.entries = [
            BarEntry(asset: first, price: "$612", failed: false),
            BarEntry(asset: second, price: "$61.2K", failed: false)
        ]

        view.advance(animated: true)
        XCTAssertTrue(view.isTransitioning)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "BTC")
        XCTAssertNotNil(view.outgoingLayer.contents)
        XCTAssertNotNil(view.currentLayer.contents)
        XCTAssertEqual(view.outgoingLayer.position, CGPoint(x: 50, y: 12))
        XCTAssertEqual(view.currentLayer.position, CGPoint(x: 50, y: 12))

        let outGroup = try XCTUnwrap(view.outgoingLayer.animation(forKey: "dissolveOut") as? CAAnimationGroup)
        let inGroup = try XCTUnwrap(view.currentLayer.animation(forKey: "dissolveIn") as? CAAnimationGroup)
        let outScale = try XCTUnwrap(outGroup.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform" })
        let inScale = try XCTUnwrap(inGroup.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform" })

        let outTo = try XCTUnwrap((outScale.toValue as? NSValue)?.caTransform3DValue)
        let inFrom = try XCTUnwrap((inScale.fromValue as? NSValue)?.caTransform3DValue)
        let inTo = try XCTUnwrap((inScale.toValue as? NSValue)?.caTransform3DValue)

        XCTAssertEqual(outTo.m11, MenuBarView.Transition.subtleScale, accuracy: 0.0001)
        XCTAssertEqual(outTo.m22, MenuBarView.Transition.subtleScale, accuracy: 0.0001)
        XCTAssertEqual(outTo.m41, 0)
        XCTAssertEqual(outTo.m42, 0)

        XCTAssertEqual(inFrom.m11, MenuBarView.Transition.subtleScale, accuracy: 0.0001)
        XCTAssertEqual(inFrom.m22, MenuBarView.Transition.subtleScale, accuracy: 0.0001)
        XCTAssertEqual(inFrom.m41, 0)
        XCTAssertEqual(inFrom.m42, 0)
        XCTAssertEqual(inTo.m11, 1, accuracy: 0.0001)
        XCTAssertEqual(inTo.m22, 1, accuracy: 0.0001)
        XCTAssertEqual(inTo.m42, 0)
        XCTAssertEqual(inScale.fillMode, .backwards)
        XCTAssertEqual(inScale.beginTime, MenuBarView.Transition.incomingDelay, accuracy: 0.0001)
    }

    @MainActor func testQuoteRefreshPreservesInFlightTransition() {
        let view = MenuBarView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        let first = Asset(symbol: "XMR")
        let second = Asset(symbol: "BTC")
        let initial = [
            BarEntry(asset: first, price: "$612", failed: false),
            BarEntry(asset: second, price: "$61.2K", failed: false)
        ]
        view.entries = initial
        view.advance(animated: true)
        XCTAssertTrue(view.isTransitioning)

        // Identical rebuild (e.g. refresh start) must leave the transition untouched.
        view.entries = initial
        XCTAssertTrue(view.isTransitioning)
        XCTAssertNotNil(view.currentLayer.animation(forKey: "dissolveIn"))

        // Price update for the active symbol must update contents without cancelling the dissolve.
        view.entries = [
            BarEntry(asset: first, price: "$615", failed: false),
            BarEntry(asset: second, price: "$62.0K", failed: false)
        ]
        XCTAssertTrue(view.isTransitioning)
        XCTAssertEqual(view.currentEntry?.price, "$62.0K")
        XCTAssertNotNil(view.currentLayer.animation(forKey: "dissolveIn"))

        // Removing the active symbol cleanly ends the transition.
        view.entries = [BarEntry(asset: first, price: "$615", failed: false)]
        XCTAssertFalse(view.isTransitioning)
        XCTAssertNil(view.outgoingLayer.animation(forKey: "dissolveOut"))
        XCTAssertNil(view.currentLayer.animation(forKey: "dissolveIn"))
    }

    @MainActor func testReduceMotionAdvanceSkipsAnimations() {
        let view = MenuBarView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        view.entries = [
            BarEntry(asset: Asset(symbol: "XMR"), price: "$612", failed: false),
            BarEntry(asset: Asset(symbol: "BTC"), price: "$61.2K", failed: false)
        ]
        view.advance(animated: false)
        XCTAssertFalse(view.isTransitioning)
        XCTAssertEqual(view.currentEntry?.asset.symbol, "BTC")
        XCTAssertNil(view.outgoingLayer.animation(forKey: "dissolveOut"))
        XCTAssertNil(view.currentLayer.animation(forKey: "dissolveIn"))
    }

    @MainActor func testIconURLHandlesCryptoStocksAndSpecialSymbols() {
        XCTAssertEqual(
            Store.iconURL(for: Asset(symbol: "XMR", crypto: true))?.absoluteString,
            "https://cdn.jsdelivr.net/gh/spothq/cryptocurrency-icons@master/128/color/xmr.png"
        )
        XCTAssertEqual(
            Store.iconURL(for: Asset(symbol: "AAPL", crypto: false))?.absoluteString,
            "https://financialmodelingprep.com/image-stock/AAPL.png"
        )
        XCTAssertEqual(
            Store.iconURL(for: Asset(symbol: "^GSPC", crypto: false))?.absoluteString,
            "https://financialmodelingprep.com/image-stock/%5EGSPC.png"
        )
    }
}
