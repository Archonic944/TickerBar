import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

struct Asset: Codable, Identifiable, Hashable {
    var id = UUID()
    var symbol = "XMR"
    var crypto = true
    var icon: Data?
    var monochrome = false
    var invertMonochrome: Bool?
    var iconSize: Double?
    var displayedIconSize: Double { min(22, max(8, iconSize ?? 16)) }
    var query: String { crypto ? "\(symbol)-USD" : symbol }
}
enum ChangeRange: String, CaseIterable, Identifiable {
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case fourHours = "4h"
    case oneDay = "1d"
    case fiveDays = "5d"
    case oneMonth = "1mo"
    case threeMonths = "3mo"
    case sixMonths = "6mo"
    case ytd = "ytd"
    case oneYear = "1y"
    case twoYears = "2y"
    case fiveYears = "5y"
    case tenYears = "10y"
    case max = "max"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fifteenMinutes: return "15m"
        case .oneHour: return "1h"
        case .fourHours: return "4h"
        case .oneDay: return "1D"
        case .fiveDays: return "5D"
        case .oneMonth: return "1M"
        case .threeMonths: return "3M"
        case .sixMonths: return "6M"
        case .ytd: return "YTD"
        case .oneYear: return "1Y"
        case .twoYears: return "2Y"
        case .fiveYears: return "5Y"
        case .tenYears: return "10Y"
        case .max: return "Max"
        }
    }
    var intradayLookback: TimeInterval? {
        switch self {
        case .fifteenMinutes: return 15 * 60
        case .oneHour: return 60 * 60
        case .fourHours: return 4 * 60 * 60
        default: return nil
        }
    }
    var queryRange: String { intradayLookback != nil ? "1d" : rawValue }
    var queryInterval: String {
        if intradayLookback != nil { return "1m" }
        switch self {
        case .max: return "1mo"
        case .fiveYears, .tenYears: return "1wk"
        default: return "1d"
        }
    }
}

struct Quote: Decodable {
    let regularMarketPrice: Double
    let currency: String
    let regularMarketTime: Double
    let regularMarketChangePercent: Double?
    let chartPreviousClose: Double?
    var rangeChangePercent: Double?

    enum CodingKeys: String, CodingKey {
        case regularMarketPrice, currency, regularMarketTime, regularMarketChangePercent, chartPreviousClose
    }

    init(
        regularMarketPrice: Double,
        currency: String,
        regularMarketTime: Double,
        regularMarketChangePercent: Double? = nil,
        chartPreviousClose: Double? = nil,
        rangeChangePercent: Double? = nil
    ) {
        self.regularMarketPrice = regularMarketPrice
        self.currency = currency
        self.regularMarketTime = regularMarketTime
        self.regularMarketChangePercent = regularMarketChangePercent
        self.chartPreviousClose = chartPreviousClose
        self.rangeChangePercent = rangeChangePercent
    }

    func changePercent(for range: ChangeRange = .oneDay) -> Double? {
        if let rangeChangePercent, rangeChangePercent.isFinite { return rangeChangePercent }
        if range == .oneDay, let pct = regularMarketChangePercent, pct.isFinite { return pct }
        if let prev = chartPreviousClose, prev.isFinite, prev > 0 {
            return ((regularMarketPrice - prev) / prev) * 100
        }
        return nil
    }
}
struct ChartResponse: Decodable {
    struct Chart: Decodable {
        struct Result: Decodable {
            struct Indicators: Decodable {
                struct QuoteSeries: Decodable { let close: [Double?]? }
                let quote: [QuoteSeries]?
            }
            let meta: Quote
            let timestamp: [Double]?
            let indicators: Indicators?
        }
        let result: [Result]?
    }
    let chart: Chart
}
enum QuoteError: LocalizedError {
    case unavailable
    var errorDescription: String? { "Quote unavailable. Check the symbol and try again." }
}
func decodeQuote(_ data: Data, range: ChangeRange = .oneDay) throws -> Quote {
    guard let result = try JSONDecoder().decode(ChartResponse.self, from: data).chart.result?.first else {
        throw QuoteError.unavailable
    }
    var quote = result.meta
    guard quote.regularMarketPrice.isFinite, quote.regularMarketPrice > 0 else { throw QuoteError.unavailable }
    if let lookback = range.intradayLookback,
       let timestamps = result.timestamp,
       let closes = result.indicators?.quote?.first?.close,
       !timestamps.isEmpty {
        let count = min(timestamps.count, closes.count)
        let referenceTime = max(quote.regularMarketTime, timestamps[count - 1])
        let targetTime = referenceTime - lookback
        var baseline: Double?
        for i in stride(from: count - 1, through: 0, by: -1) {
            if let close = closes[i], close.isFinite, close > 0 {
                baseline = close
                if timestamps[i] <= targetTime { break }
            }
        }
        if let baseline, baseline > 0 {
            quote.rangeChangePercent = ((quote.regularMarketPrice - baseline) / baseline) * 100
        }
    }
    return quote
}
func priceText(_ quote: Quote, significantDigits: Int = 3) -> String {
    let digits = max(1, significantDigits)
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "en_US")
    formatter.usesSignificantDigits = true
    formatter.minimumSignificantDigits = digits
    formatter.maximumSignificantDigits = digits
    var value = quote.regularMarketPrice
    let suffixes = ["", "K", "M", "B", "T"]
    var unit = 0
    let scaleThreshold = 1000.0 - 0.5 * pow(10.0, 3.0 - Double(digits))
    while value >= scaleThreshold && unit < suffixes.count - 1 { value /= 1000; unit += 1 }
    return (formatter.string(from: NSNumber(value: value)) ?? "—") + suffixes[unit]
}

func changePercentText(_ percent: Double) -> String {
    guard percent.isFinite else { return "0.0%" }
    if abs(percent) < 0.05 { return "0.0%" }
    let sign = percent > 0 ? "+" : "-"
    let magnitude = abs(percent)
    if magnitude >= 10_000 {
        return String(format: "%@%.0fK%%", sign, magnitude / 1000)
    }
    if magnitude >= 1_000 {
        return String(format: "%@%.0f%%", sign, magnitude)
    }
    return String(format: "%+.1f%%", percent)
}

func intervalLabel(_ seconds: TimeInterval) -> String {
    if seconds >= 3600, seconds.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(seconds / 3600))h" }
    if seconds >= 60, seconds.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(seconds / 60))m" }
    if seconds.truncatingRemainder(dividingBy: 1) == 0 { return "\(Int(seconds))s" }
    return String(format: "%gs", seconds)
}

@MainActor final class Store: ObservableObject {
    static let rotationOptions: [TimeInterval] = [0.5, 1, 1.5, 2, 3, 5, 10, 15, 30, 60]
    static let refreshOptions: [TimeInterval] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 900, 1800, 3600]
    @Published var assets: [Asset] = []
    @Published var quotes: [UUID: Quote] = [:]
    @Published var errors: [UUID: String] = [:]
    @Published var iconMessage: [UUID: String] = [:]
    @Published var fetchingIcons: Set<UUID> = []
    @Published var refreshing = false
    @Published var significantDigits: Int
    @Published var rotationInterval: TimeInterval
    @Published var refreshInterval: TimeInterval
    @Published var showPercentChange: Bool
    @Published var changeRange: ChangeRange
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var loginRequiresApproval = SMAppService.mainApp.status == .requiresApproval
    @Published var loginError: String?
    var isInApplicationsFolder: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        let userApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps + "/")
    }
    var statusItem: NSStatusItem?
    var barView: MenuBarView?
    var timer: Timer?
    var showSettings: (() -> Void)?
    init() {
        let savedDigits = UserDefaults.standard.integer(forKey: "significantDigits")
        significantDigits = savedDigits >= 1 ? savedDigits : 3
        let savedRotation = UserDefaults.standard.double(forKey: "rotationInterval")
        rotationInterval = Self.rotationOptions.contains(savedRotation) ? savedRotation : MenuBarView.Transition.rotationInterval
        let savedRefresh = UserDefaults.standard.double(forKey: "refreshInterval")
        refreshInterval = Self.refreshOptions.contains(savedRefresh) ? savedRefresh : 60
        showPercentChange = UserDefaults.standard.bool(forKey: "showPercentChange")
        changeRange = UserDefaults.standard.string(forKey: "changeRange").flatMap(ChangeRange.init(rawValue:)) ?? .oneDay

        let initialLaunch: Bool
        if let data = UserDefaults.standard.data(forKey: "assets"), let saved = try? JSONDecoder().decode([Asset].self, from: data), !saved.isEmpty {
            assets = saved
            initialLaunch = false
        } else {
            assets = [Asset()]
            initialLaunch = true
        }
        rebuild()
        scheduleRefreshTimer()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        Task { await refresh() }
        if initialLaunch, let first = assets.first {
            Task { await fetchIcon(first, silent: true) }
        }
    }
    func scheduleRefreshTimer() {
        timer?.invalidate()
        let nextTimer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        nextTimer.tolerance = min(5, refreshInterval * 0.1)
        RunLoop.main.add(nextTimer, forMode: .common)
        timer = nextTimer
    }
    func setSignificantDigits(_ value: Int) {
        let clamped = max(1, value)
        guard clamped != significantDigits else { return }
        significantDigits = clamped
        UserDefaults.standard.set(clamped, forKey: "significantDigits")
        rebuild()
    }
    func setRotationInterval(_ value: TimeInterval) {
        guard Self.rotationOptions.contains(value), value != rotationInterval else { return }
        rotationInterval = value
        UserDefaults.standard.set(value, forKey: "rotationInterval")
        rebuild()
    }
    func setRefreshInterval(_ value: TimeInterval) {
        guard Self.refreshOptions.contains(value), value != refreshInterval else { return }
        refreshInterval = value
        UserDefaults.standard.set(value, forKey: "refreshInterval")
        scheduleRefreshTimer()
    }
    func setShowPercentChange(_ enabled: Bool) {
        guard enabled != showPercentChange else { return }
        showPercentChange = enabled
        UserDefaults.standard.set(enabled, forKey: "showPercentChange")
        rebuild()
        if enabled && changeRange != .oneDay {
            Task { await refresh() }
        }
    }
    func setChangeRange(_ range: ChangeRange) {
        guard range != changeRange else { return }
        changeRange = range
        UserDefaults.standard.set(range.rawValue, forKey: "changeRange")
        rebuild()
        Task { await refresh() }
    }
    func resetSettings() {
        for key in ["significantDigits", "rotationInterval", "refreshInterval", "showPercentChange", "changeRange"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            try? SMAppService.mainApp.unregister()
        }
        refreshLoginStatus()
        significantDigits = 3
        rotationInterval = MenuBarView.Transition.rotationInterval
        refreshInterval = 60
        showPercentChange = false
        changeRange = .oneDay
        rebuild()
        scheduleRefreshTimer()
    }
    func clearAllTickers() {
        UserDefaults.standard.removeObject(forKey: "assets")
        quotes.removeAll()
        errors.removeAll()
        iconMessage.removeAll()
        let defaultAsset = Asset()
        assets = [defaultAsset]
        rebuild()
        Task { await refresh() }
        Task { await fetchIcon(defaultAsset, silent: true) }
    }
    func formattedPrice(for id: UUID) -> String {
        quotes[id].map { priceText($0, significantDigits: significantDigits) } ?? "…"
    }
    @objc func wake() { Task { await refresh() } }
    @objc func appDidBecomeActive() { refreshLoginStatus() }
    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        login = status == .enabled
        loginRequiresApproval = status == .requiresApproval
        if status == .requiresApproval {
            loginError = "Allow TickerBar in System Settings → Login Items."
        } else if status == .enabled || status == .notRegistered {
            loginError = nil
        }
    }
    func save() {
        if let data = try? JSONEncoder().encode(assets) { UserDefaults.standard.set(data, forKey: "assets") }
        rebuild()
    }
    func add(symbol: String, crypto: Bool) {
        let clean = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, clean.count <= 24, clean.range(of: "^[A-Z0-9.^=\\-]+$", options: .regularExpression) != nil else { return }
        guard !assets.contains(where: { $0.symbol == clean && $0.crypto == crypto }) else { return }
        let asset = Asset(symbol: clean, crypto: crypto)
        assets.append(asset)
        save()
        Task { await refresh() }
        Task { await fetchIcon(asset, silent: true) }
    }
    func remove(_ id: UUID) {
        guard assets.count > 1 else { return }
        assets.removeAll { $0.id == id }
        quotes[id] = nil; errors[id] = nil
        save()
    }
    func change(_ id: UUID, _ body: (inout Asset) -> Void) {
        guard let i = assets.firstIndex(where: { $0.id == id }) else { return }
        body(&assets[i]); save()
    }
    func rebuild() {
        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        let view = barView ?? MenuBarView(frame: .zero)
        barView = view
        view.onCurrentChange = { [weak self] entry in
            self?.statusItem?.button?.setAccessibilityLabel("\(entry.asset.symbol) \(entry.price)")
            self?.statusItem?.button?.toolTip = "\(entry.asset.query) · Yahoo Finance"
        }
        view.rotationInterval = rotationInterval
        view.entries = assets.map { asset in
            BarEntry(
                asset: asset,
                price: formattedPrice(for: asset.id),
                failed: errors[asset.id] != nil,
                changePercent: showPercentChange ? quotes[asset.id]?.changePercent(for: changeRange) : nil
            )
        }
        let width = view.requiredWidth
        if item.length != width { item.length = width }
        if item.button?.title.isEmpty == false { item.button?.title = "" }
        if view.superview == nil { item.button?.addSubview(view) }
        let targetFrame = NSRect(x: 0, y: 0, width: width, height: NSStatusBar.system.thickness)
        if view.frame != targetFrame { view.frame = targetFrame }
        let menu = NSMenu()
        for asset in assets {
            let changeSuffix = showPercentChange ? (quotes[asset.id]?.changePercent(for: changeRange).map { " (\(changePercentText($0)) \(changeRange.label))" } ?? "") : ""
            menu.addItem(withTitle: "\(asset.query) · \(formattedPrice(for: asset.id))\(changeSuffix)", action: nil, keyEquivalent: "")
            if let quote = quotes[asset.id] {
                menu.addItem(withTitle: "Quote: \(Date(timeIntervalSince1970: quote.regularMarketTime).formatted(date: .abbreviated, time: .standard))", action: nil, keyEquivalent: "")
            }
            if let error = errors[asset.id] { menu.addItem(withTitle: error, action: nil, keyEquivalent: "") }
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Yahoo Finance", action: nil, keyEquivalent: "")
        let refresh = menu.addItem(withTitle: refreshing ? "Refreshing…" : "Refresh", action: #selector(refreshClicked), keyEquivalent: "r")
        refresh.target = self; refresh.isEnabled = !refreshing
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(settingsClicked), keyEquivalent: ",")
        settings.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit TickerBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu
    }
    @objc func settingsClicked() { showSettings?() }
    @objc func refreshClicked() { Task { await refresh() } }
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true; rebuild()
        let snapshot = assets
        let activeRange = showPercentChange ? changeRange : .oneDay
        await withTaskGroup(of: (UUID, Quote?, String?).self) { group in
            for asset in snapshot {
                group.addTask {
                    do {
                        var parts = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/")!
                        parts.path += asset.query
                        parts.queryItems = [
                            .init(name: "interval", value: activeRange.queryInterval),
                            .init(name: "range", value: activeRange.queryRange)
                        ]
                        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw QuoteError.unavailable }
                        return (asset.id, try decodeQuote(data, range: activeRange), nil)
                    } catch { return (asset.id, nil, error.localizedDescription) }
                }
            }
            for await (id, quote, error) in group where assets.contains(where: { $0.id == id }) {
                if let quote { quotes[id] = quote }
                errors[id] = error
            }
        }
        refreshing = false; rebuild()
        // Re-fetch if an asset was added or the % change range changed while this request was in flight.
        let latestRange = showPercentChange ? changeRange : .oneDay
        if latestRange != activeRange || assets.contains(where: { asset in !snapshot.contains(where: { $0.id == asset.id }) }) {
            await refresh()
        }
    }
    func chooseIcon(_ asset: Asset) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do { try installIcon(Data(contentsOf: url), for: asset.id) }
            catch { iconMessage[asset.id] = error.localizedDescription }
        }
    }
    func installIcon(_ data: Data, for id: UUID) throws {
        guard data.count <= 5_000_000, let bitmap = NSBitmapImageRep(data: data),
              bitmap.pixelsWide <= 4096, bitmap.pixelsHigh <= 4096,
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "TickerBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose an image under 5 MB and 4096 × 4096 pixels."])
        }
        change(id) { $0.icon = png }; iconMessage[id] = nil
    }
    static func iconURL(for asset: Asset) -> URL? {
        let rawName = asset.crypto ? asset.symbol.lowercased() : asset.symbol
        guard let encoded = rawName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        if asset.crypto {
            return URL(string: "https://cdn.jsdelivr.net/gh/spothq/cryptocurrency-icons@master/128/color/\(encoded).png")
        }
        // Financial Modeling Prep's public symbol images; unsupported symbols return an error.
        return URL(string: "https://financialmodelingprep.com/image-stock/\(encoded).png")
    }
    func fetchIcon(_ asset: Asset, silent: Bool = false) async {
        guard !fetchingIcons.contains(asset.id) else { return }
        fetchingIcons.insert(asset.id); iconMessage[asset.id] = nil
        defer { fetchingIcons.remove(asset.id) }
        do {
            guard let url = Self.iconURL(for: asset) else { throw QuoteError.unavailable }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw QuoteError.unavailable }
            if silent, assets.first(where: { $0.id == asset.id })?.icon != nil { return }
            try installIcon(data, for: asset.id)
        } catch {
            if !silent { iconMessage[asset.id] = "No icon found. You can choose a PNG instead." }
        }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
        } catch {
            refreshLoginStatus()
            loginError = error.localizedDescription
        }
    }
    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    @State var symbol = ""
    @State var crypto = true
    @State var confirmReset = false
    @State var confirmClearTickers = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TickerBar").font(.title2.bold())
                    Text("Prices in your menu bar").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") { Task { await store.refresh() } }.disabled(store.refreshing)
            }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(store.assets) { asset in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                if let image = BarEntry(asset: asset, price: "", failed: false).image {
                                    Image(nsImage: image).renderingMode(asset.monochrome ? .template : .original).resizable().scaledToFit().frame(width: asset.displayedIconSize, height: asset.displayedIconSize).frame(width: 26, height: 26)
                                }
                                Text(asset.symbol).font(.headline)
                                Text(asset.crypto ? "Crypto · USD" : "Stock").foregroundStyle(.secondary)
                                Spacer()
                                Text(store.formattedPrice(for: asset.id)).monospacedDigit()
                                Button { store.remove(asset.id) } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).help("Remove \(asset.symbol)").disabled(store.assets.count == 1)
                            }
                            HStack {
                                Button(store.fetchingIcons.contains(asset.id) ? "Fetching…" : "Fetch Icon") { Task { await store.fetchIcon(asset) } }
                                    .disabled(store.fetchingIcons.contains(asset.id))
                                Button("Choose PNG…") { store.chooseIcon(asset) }
                                if asset.icon != nil {
                                    Button("Use Ticker") { store.change(asset.id) { $0.icon = nil } }
                                    Toggle("Monochrome", isOn: Binding(get: { asset.monochrome }, set: { value in store.change(asset.id) { $0.monochrome = value } }))
                                    if asset.monochrome {
                                        Toggle("Invert", isOn: Binding(get: { asset.invertMonochrome ?? false }, set: { value in store.change(asset.id) { $0.invertMonochrome = value } }))
                                    }
                                }
                            }
                            if asset.icon != nil {
                                HStack(spacing: 10) {
                                    Text("Logo size")
                                    Button("−") { store.change(asset.id) { $0.iconSize = $0.displayedIconSize - 1 } }
                                        .disabled(asset.displayedIconSize <= 8).help("Smaller logo")
                                    Text("\(Int(asset.displayedIconSize)) pt").monospacedDigit().frame(width: 42)
                                    Button("+") { store.change(asset.id) { $0.iconSize = $0.displayedIconSize + 1 } }
                                        .disabled(asset.displayedIconSize >= 22).help("Larger logo")
                                }
                            }
                            if let message = store.iconMessage[asset.id] { Text(message).font(.caption).foregroundStyle(.secondary) }
                            if let error = store.errors[asset.id] { Text(error).font(.caption).foregroundStyle(.orange) }
                        }.padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            HStack {
                Picker("Type", selection: $crypto) { Text("Crypto").tag(true); Text("Stock").tag(false) }.labelsHidden().frame(width: 110)
                TextField(crypto ? "Symbol, e.g. XMR or BTC" : "Symbol, e.g. AAPL or MSFT", text: $symbol).onSubmit(add)
                Button("Add", action: add).disabled(symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Divider()
            HStack(spacing: 16) {
                HStack(spacing: 8) {
                    Text("Sig figs")
                    Button("−") { store.setSignificantDigits(store.significantDigits - 1) }
                        .disabled(store.significantDigits <= 1).help("Fewer significant figures")
                    Text("\(store.significantDigits)").monospacedDigit().frame(minWidth: 22)
                    Button("+") { store.setSignificantDigits(store.significantDigits + 1) }
                        .help("More significant figures")
                }
                Spacer()
                HStack(spacing: 6) {
                    Text("Cycle")
                    Picker("Cycle", selection: Binding(get: { store.rotationInterval }, set: store.setRotationInterval)) {
                        ForEach(Store.rotationOptions, id: \.self) { seconds in
                            Text(intervalLabel(seconds)).tag(seconds)
                        }
                    }.labelsHidden().frame(width: 76)
                }
                HStack(spacing: 6) {
                    Text("Refresh")
                    Picker("Refresh", selection: Binding(get: { store.refreshInterval }, set: store.setRefreshInterval)) {
                        ForEach(Store.refreshOptions, id: \.self) { seconds in
                            Text(intervalLabel(seconds)).tag(seconds)
                        }
                    }.labelsHidden().frame(width: 76)
                }
            }
            HStack(spacing: 14) {
                Toggle("Show % change", isOn: Binding(get: { store.showPercentChange }, set: store.setShowPercentChange))
                if store.showPercentChange {
                    HStack(spacing: 6) {
                        Text("Since when?")
                        Picker("Since when?", selection: Binding(get: { store.changeRange }, set: store.setChangeRange)) {
                            ForEach(ChangeRange.allCases) { range in
                                Text(range.label).tag(range)
                            }
                        }.labelsHidden().frame(width: 72)
                    }
                }
                Spacer()
            }
            HStack(spacing: 12) {
                Toggle("Open at login", isOn: Binding(get: { store.login }, set: store.setLogin))
                if store.loginRequiresApproval {
                    Button("Open Login Items…") { store.openLoginItemsSettings() }.controlSize(.small)
                }
                Spacer()
                Button("Reset Settings") { confirmReset = true }
                Button("Clear All Tickers") { confirmClearTickers = true }
            }
            if let error = store.loginError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            } else if !store.isInApplicationsFolder {
                Text("Move TickerBar to Applications so Open at login stays working.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Yahoo Finance · Stock quotes may be delayed")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 610, height: 570)
            .alert("Reset settings?", isPresented: $confirmReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive) { store.resetSettings() }
            } message: {
                Text("This restores default sig figs, cycle speed, refresh speed, % change, and login setting. Your tickers will not be removed.")
            }
            .alert("Clear all tickers?", isPresented: $confirmClearTickers) {
                Button("Cancel", role: .cancel) {}
                Button("Clear All", role: .destructive) { store.clearAllTickers() }
            } message: {
                Text("This removes all saved tickers and restores the default XMR ticker.")
            }
    }
    func add() { store.add(symbol: symbol, crypto: crypto); symbol = "" }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var store: Store!
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        store = Store()
        store.showSettings = { [weak self] in self?.openSettings() }
    }
    func openSettings() {
        store.refreshLoginStatus()
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 610, height: 570), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "TickerBar Settings"
            window.contentView = NSHostingView(rootView: SettingsView(store: store))
            window.isReleasedWhenClosed = false
            window.center(); self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openSettings(); return true }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
