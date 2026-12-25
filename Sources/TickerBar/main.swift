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
struct Quote: Decodable {
    let regularMarketPrice: Double
    let currency: String
    let regularMarketTime: Double
}
struct ChartResponse: Decodable {
    struct Chart: Decodable {
        struct Result: Decodable { let meta: Quote }
        let result: [Result]?
    }
    let chart: Chart
}
enum QuoteError: LocalizedError {
    case unavailable
    var errorDescription: String? { "Quote unavailable. Check the symbol and try again." }
}
func decodeQuote(_ data: Data) throws -> Quote {
    guard let quote = try JSONDecoder().decode(ChartResponse.self, from: data).chart.result?.first?.meta,
          quote.regularMarketPrice.isFinite, quote.regularMarketPrice > 0 else { throw QuoteError.unavailable }
    return quote
}
func priceText(_ quote: Quote) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "en_US")
    formatter.usesSignificantDigits = true
    formatter.minimumSignificantDigits = 3
    formatter.maximumSignificantDigits = 3
    var value = quote.regularMarketPrice
    let suffixes = ["", "K", "M", "B", "T"]
    var unit = 0
    while value >= 999.5 && unit < suffixes.count - 1 { value /= 1000; unit += 1 }
    return (formatter.string(from: NSNumber(value: value)) ?? "—") + suffixes[unit]
}

@MainActor final class Store: ObservableObject {
    @Published var assets: [Asset] = []
    @Published var quotes: [UUID: Quote] = [:]
    @Published var errors: [UUID: String] = [:]
    @Published var iconMessage: [UUID: String] = [:]
    @Published var fetchingIcons: Set<UUID> = []
    @Published var refreshing = false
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
        let initialLaunch: Bool
        if let data = UserDefaults.standard.data(forKey: "assets"), let saved = try? JSONDecoder().decode([Asset].self, from: data), !saved.isEmpty {
            assets = saved
            initialLaunch = false
        } else {
            assets = [Asset()]
            initialLaunch = true
        }
        rebuild()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in await self?.refresh() } }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        Task { await refresh() }
        if initialLaunch, let first = assets.first {
            Task { await fetchIcon(first, silent: true) }
        }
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
        view.entries = assets.map { asset in
            BarEntry(asset: asset, price: quotes[asset.id].map(priceText) ?? "…", failed: errors[asset.id] != nil)
        }
        let width = view.requiredWidth
        if item.length != width { item.length = width }
        if item.button?.title.isEmpty == false { item.button?.title = "" }
        if view.superview == nil { item.button?.addSubview(view) }
        let targetFrame = NSRect(x: 0, y: 0, width: width, height: NSStatusBar.system.thickness)
        if view.frame != targetFrame { view.frame = targetFrame }
        let menu = NSMenu()
        for asset in assets {
            menu.addItem(withTitle: "\(asset.query) · \(quotes[asset.id].map(priceText) ?? "…")", action: nil, keyEquivalent: "")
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
        await withTaskGroup(of: (UUID, Quote?, String?).self) { group in
            for asset in snapshot {
                group.addTask {
                    do {
                        var parts = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/")!
                        parts.path += asset.query
                        parts.queryItems = [.init(name: "interval", value: "1d"), .init(name: "range", value: "1d")]
                        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw QuoteError.unavailable }
                        return (asset.id, try decodeQuote(data), nil)
                    } catch { return (asset.id, nil, error.localizedDescription) }
                }
            }
            for await (id, quote, error) in group where assets.contains(where: { $0.id == id }) {
                if let quote { quotes[id] = quote }
                errors[id] = error
            }
        }
        refreshing = false; rebuild()
        // An asset added during a request should also get its first quote.
        if assets.contains(where: { asset in !snapshot.contains(where: { $0.id == asset.id }) }) { await refresh() }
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
                                Text(store.quotes[asset.id].map(priceText) ?? "…").monospacedDigit()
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
            HStack(spacing: 12) {
                Toggle("Open at login", isOn: Binding(get: { store.login }, set: store.setLogin))
                if store.loginRequiresApproval {
                    Button("Open Login Items…") { store.openLoginItemsSettings() }.controlSize(.small)
                }
            }
            if let error = store.loginError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            } else if !store.isInApplicationsFolder {
                Text("Move TickerBar to Applications so Open at login stays working.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Refreshes every minute · Yahoo Finance · Stock quotes may be delayed")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(22).frame(width: 610, height: 510)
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
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 610, height: 510), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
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
