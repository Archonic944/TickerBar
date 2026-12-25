import AppKit
import QuartzCore

struct BarEntry: Hashable {
    static let iconSpacing: CGFloat = 4
    private static let iconCache: NSCache<NSData, NSImage> = {
        let cache = NSCache<NSData, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    let asset: Asset
    let price: String
    let changePercent: Double?
    let failed: Bool
    let image: NSImage?
    let imageSize: NSSize
    let width: CGFloat

    var text: String { (asset.icon == nil ? "\(asset.symbol) " : "") + price + (failed ? " !" : "") }
    var changeText: String? { changePercent.map(changePercentText) }

    init(asset: Asset, price: String, failed: Bool, changePercent: Double? = nil) {
        self.asset = asset
        self.price = price
        self.changePercent = changePercent
        self.failed = failed

        let resolvedImage: NSImage?
        if let data = asset.icon {
            if asset.monochrome {
                resolvedImage = Monochrome.image(from: data, inverted: asset.invertMonochrome ?? false)
            } else if let cached = Self.iconCache.object(forKey: data as NSData) {
                resolvedImage = cached
            } else if let decoded = NSImage(data: data) {
                Self.iconCache.setObject(decoded, forKey: data as NSData)
                resolvedImage = decoded
            } else {
                resolvedImage = nil
            }
        } else {
            resolvedImage = nil
        }
        self.image = resolvedImage

        if let resolvedImage, resolvedImage.size.width > 0, resolvedImage.size.height > 0 {
            let side = asset.displayedIconSize
            let factor = side / max(resolvedImage.size.width, resolvedImage.size.height)
            self.imageSize = NSSize(width: resolvedImage.size.width * factor, height: resolvedImage.size.height * factor)
        } else {
            self.imageSize = .zero
        }

        let label = (asset.icon == nil ? "\(asset.symbol) " : "") + price + (failed ? " !" : "")
        let fullLabel = changePercent.map { "\(label) \(changePercentText($0))" } ?? label
        let textWidth = (fullLabel as NSString).size(withAttributes: [.font: MenuBarView.font]).width
        self.width = ceil(textWidth) + (resolvedImage == nil ? 0 : self.imageSize.width + Self.iconSpacing)
    }

    static func == (lhs: BarEntry, rhs: BarEntry) -> Bool {
        lhs.asset == rhs.asset && lhs.price == rhs.price && lhs.changePercent == rhs.changePercent && lhs.failed == rhs.failed
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(asset)
        hasher.combine(price)
        hasher.combine(changePercent)
        hasher.combine(failed)
    }
}

final class MenuBarView: NSView {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)

    enum Transition {
        static let rotationInterval: TimeInterval = 3.0
        static let outgoingDuration: TimeInterval = 0.20
        static let incomingDelay: TimeInterval = 0.08
        static let incomingDuration: TimeInterval = 0.26
        static var totalDuration: TimeInterval { incomingDelay + incomingDuration }
        static let subtleScale: CGFloat = 0.93
    }

    private struct RenderEnvironment: Equatable {
        let size: NSSize
        let scale: CGFloat
        let appearanceName: NSAppearance.Name
        let highlighted: Bool
    }

    private static let disabledActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "contents": NSNull(),
        "contentsScale": NSNull(),
        "opacity": NSNull(),
        "transform": NSNull(),
        "hidden": NSNull(),
        "sublayers": NSNull()
    ]

    var entries: [BarEntry] = [] {
        didSet {
            guard entries != oldValue else { return }
            let activeSet = Set(entries)
            renderedImages = renderedImages.filter { activeSet.contains($0.key) || $0.key == outgoingEntry }

            let previousID = oldValue.indices.contains(currentIndex) ? oldValue[currentIndex].asset.id : nil
            if let previousID, let preservedIndex = entries.firstIndex(where: { $0.asset.id == previousID }) {
                currentIndex = preservedIndex
                if entries.count <= 1 {
                    finishTransition()
                } else if isTransitioning {
                    // Refresh incoming layer artwork in place without snapping an active dissolve.
                    updateCurrentLayerContents()
                } else {
                    renderRestingState()
                }
            } else {
                currentIndex = 0
                finishTransition()
                resetRotationTimer()
            }

            updateRotationTimer()
            if let currentEntry { onCurrentChange?(currentEntry) }
        }
    }

    private(set) var currentIndex = 0
    var currentEntry: BarEntry? { entries.indices.contains(currentIndex) ? entries[currentIndex] : nil }
    var onCurrentChange: ((BarEntry) -> Void)?
    var rotationInterval: TimeInterval = Transition.rotationInterval {
        didSet {
            let clamped = max(0.5, rotationInterval)
            if clamped != rotationInterval {
                rotationInterval = clamped
                return
            }
            if rotationInterval != oldValue {
                resetRotationTimer()
            }
        }
    }

    // Reserve only the widest single entry; NSStatusItem already adds standard horizontal margins around item.length.
    var requiredWidth: CGFloat { entries.map(\.width).max() ?? 0 }

    let outgoingLayer = CALayer()
    let currentLayer = CALayer()
    private(set) var isTransitioning = false

    private var outgoingEntry: BarEntry?
    private var transitionGeneration: UInt64 = 0
    private var rotationTimer: Timer?
    private var renderedEnvironment: RenderEnvironment?
    private var renderedImages: [BarEntry: CGImage] = [:]

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayers()
    }

    deinit {
        rotationTimer?.invalidate()
    }

    // Let the containing status button handle clicks and the standard menu highlight.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            invalidateRenderCacheIfNeeded()
            updateRotationTimer()
        } else {
            rotationTimer?.invalidate()
            rotationTimer = nil
            finishTransition()
        }
    }

    override func layout() {
        super.layout()
        syncLayerGeometry()
        invalidateRenderCacheIfNeeded()
    }

    override func updateLayer() {
        syncLayerGeometry()
        invalidateRenderCacheIfNeeded()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateRenderCacheIfNeeded()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncLayerGeometry()
        invalidateRenderCacheIfNeeded()
    }

    func advance(animated: Bool) {
        guard entries.count > 1 else { return }
        if isTransitioning {
            finishTransition()
        }
        let previousEntry = currentEntry
        currentIndex = (currentIndex + 1) % entries.count
        if let currentEntry { onCurrentChange?(currentEntry) }

        guard animated, let previousEntry, let nextEntry = currentEntry, bounds.width > 0, bounds.height > 0 else {
            finishTransition()
            return
        }

        syncLayerGeometry()
        _ = currentRenderEnvironment()

        outgoingEntry = previousEntry
        isTransitioning = true
        transitionGeneration &+= 1
        let generation = transitionGeneration

        let outgoingImage = renderedImage(for: previousEntry)
        let incomingImage = renderedImage(for: nextEntry)
        let subtleTransform = CATransform3DMakeScale(Transition.subtleScale, Transition.subtleScale, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingLayer.removeAllAnimations()
        currentLayer.removeAllAnimations()

        // Set terminal model values first so animation removal never flashes.
        outgoingLayer.contents = outgoingImage
        outgoingLayer.opacity = 0
        outgoingLayer.transform = subtleTransform

        currentLayer.contents = incomingImage
        currentLayer.opacity = 1
        currentLayer.transform = CATransform3DIdentity
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.transitionGeneration == generation else { return }
            self.clearOutgoingState()
        }

        let outgoingFade = CABasicAnimation(keyPath: "opacity")
        outgoingFade.fromValue = 1.0
        outgoingFade.toValue = 0.0
        outgoingFade.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.0, 0.75, 1.0)

        let outgoingScale = CABasicAnimation(keyPath: "transform")
        outgoingScale.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        outgoingScale.toValue = NSValue(caTransform3D: subtleTransform)
        outgoingScale.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.0, 0.85, 1.0)

        let outgoingGroup = CAAnimationGroup()
        outgoingGroup.animations = [outgoingFade, outgoingScale]
        outgoingGroup.duration = Transition.outgoingDuration
        outgoingGroup.isRemovedOnCompletion = true

        let incomingFade = CABasicAnimation(keyPath: "opacity")
        incomingFade.beginTime = Transition.incomingDelay
        incomingFade.duration = Transition.incomingDuration
        incomingFade.fromValue = 0.0
        incomingFade.toValue = 1.0
        incomingFade.fillMode = .backwards
        incomingFade.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        let incomingScale = CABasicAnimation(keyPath: "transform")
        incomingScale.beginTime = Transition.incomingDelay
        incomingScale.duration = Transition.incomingDuration
        incomingScale.fromValue = NSValue(caTransform3D: subtleTransform)
        incomingScale.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        incomingScale.fillMode = .backwards
        incomingScale.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)

        let incomingGroup = CAAnimationGroup()
        incomingGroup.animations = [incomingFade, incomingScale]
        incomingGroup.duration = Transition.totalDuration
        incomingGroup.isRemovedOnCompletion = true

        outgoingLayer.add(outgoingGroup, forKey: "dissolveOut")
        currentLayer.add(incomingGroup, forKey: "dissolveIn")
        CATransaction.commit()
    }

    func finishTransition() {
        transitionGeneration &+= 1
        isTransitioning = false
        outgoingEntry = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingLayer.removeAllAnimations()
        currentLayer.removeAllAnimations()
        outgoingLayer.opacity = 0
        outgoingLayer.transform = CATransform3DIdentity
        outgoingLayer.contents = nil
        currentLayer.opacity = 1
        currentLayer.transform = CATransform3DIdentity
        CATransaction.commit()
        renderRestingState()
    }

    private func clearOutgoingState() {
        isTransitioning = false
        outgoingEntry = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingLayer.opacity = 0
        outgoingLayer.transform = CATransform3DIdentity
        outgoingLayer.contents = nil
        CATransaction.commit()
    }

    private func configureLayers() {
        wantsLayer = true
        for sublayer in [outgoingLayer, currentLayer] {
            sublayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            sublayer.contentsGravity = .resize
            sublayer.minificationFilter = .trilinear
            sublayer.magnificationFilter = .linear
            sublayer.isOpaque = false
            sublayer.actions = Self.disabledActions
        }
        outgoingLayer.opacity = 0
        currentLayer.opacity = 1
        ensureSublayers()
        syncLayerGeometry()
    }

    private func ensureSublayers() {
        guard let root = layer else { return }
        root.masksToBounds = false
        root.actions = Self.disabledActions
        if outgoingLayer.superlayer !== root { root.addSublayer(outgoingLayer) }
        if currentLayer.superlayer !== root { root.addSublayer(currentLayer) }
    }

    private var backingScale: CGFloat {
        max(1, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    private func syncLayerGeometry() {
        ensureSublayers()
        let scale = backingScale
        let rect = CGRect(origin: .zero, size: bounds.size)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = scale
        for sublayer in [outgoingLayer, currentLayer] {
            if sublayer.bounds != rect { sublayer.bounds = rect }
            if sublayer.position != center { sublayer.position = center }
            if sublayer.contentsScale != scale { sublayer.contentsScale = scale }
        }
        CATransaction.commit()
    }

    private func currentRenderEnvironment() -> RenderEnvironment {
        let highlighted = (superview as? NSButton)?.isHighlighted == true
        let env = RenderEnvironment(
            size: bounds.size,
            scale: backingScale,
            appearanceName: effectiveAppearance.name,
            highlighted: highlighted
        )
        if renderedEnvironment != env {
            renderedEnvironment = env
            renderedImages.removeAll(keepingCapacity: true)
        }
        return env
    }

    private func invalidateRenderCacheIfNeeded() {
        let previous = renderedEnvironment
        let current = currentRenderEnvironment()
        guard previous != current else {
            if currentLayer.contents == nil, currentEntry != nil {
                updateCurrentLayerContents()
            }
            return
        }
        if isTransitioning {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let outgoingEntry {
                outgoingLayer.contents = renderedImage(for: outgoingEntry)
            }
            if let currentEntry {
                currentLayer.contents = renderedImage(for: currentEntry)
            }
            CATransaction.commit()
        } else {
            renderRestingState()
        }
    }

    private func renderRestingState() {
        _ = currentRenderEnvironment()
        updateCurrentLayerContents()
    }

    private func updateCurrentLayerContents() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let currentEntry {
            currentLayer.contents = renderedImage(for: currentEntry)
        } else {
            currentLayer.contents = nil
        }
        CATransaction.commit()
    }

    private func updateRotationTimer() {
        let shouldRotate = window != nil && entries.count > 1
        if shouldRotate {
            guard rotationTimer == nil else { return }
            let timer = Timer(timeInterval: rotationInterval, repeats: true) { [weak self] _ in
                self?.advance(animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
            timer.tolerance = min(0.08, rotationInterval * 0.05)
            RunLoop.main.add(timer, forMode: .common)
            rotationTimer = timer
        } else {
            rotationTimer?.invalidate()
            rotationTimer = nil
        }
    }

    private func resetRotationTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        updateRotationTimer()
    }

    func renderedImage(for entry: BarEntry) -> CGImage? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let env = currentRenderEnvironment()
        if let cached = renderedImages[entry] {
            return cached
        }

        let scale = env.scale
        let pixelWidth = max(1, Int((env.size.width * scale).rounded()))
        let pixelHeight = max(1, Int((env.size.height * scale).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        guard let cgContext = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        cgContext.scaleBy(x: CGFloat(pixelWidth) / env.size.width, y: CGFloat(pixelHeight) / env.size.height)
        cgContext.interpolationQuality = .high

        let graphicsContext = NSGraphicsContext(cgContext: cgContext, flipped: false)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphicsContext
            defer { NSGraphicsContext.restoreGraphicsState() }

            let color: NSColor = env.highlighted ? .selectedMenuItemTextColor : .labelColor
            var x = snap((env.size.width - entry.width) / 2)

            if let original = entry.image {
                let size = entry.imageSize
                let rect = NSRect(
                    x: x,
                    y: snap((env.size.height - size.height) / 2),
                    width: size.width,
                    height: size.height
                )
                if entry.asset.monochrome {
                    // Tint only opaque parts of the processed foreground mask within an isolated layer.
                    cgContext.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
                    original.draw(in: rect)
                    color.setFill()
                    rect.fill(using: .sourceIn)
                    cgContext.endTransparencyLayer()
                } else {
                    original.draw(in: rect)
                }
                x += size.width + BarEntry.iconSpacing
            }

            let attributes: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: color]
            let text = entry.text as NSString
            let textSize = text.size(withAttributes: attributes)
            let textY = snap((env.size.height - textSize.height) / 2)
            text.draw(at: NSPoint(x: snap(x), y: textY), withAttributes: attributes)
            if let changeText = entry.changeText, let pct = entry.changePercent {
                let changeColor: NSColor
                if env.highlighted {
                    changeColor = color
                } else if pct >= 0.05 {
                    changeColor = .systemGreen
                } else if pct <= -0.05 {
                    changeColor = .systemRed
                } else {
                    changeColor = .secondaryLabelColor
                }
                let changeString = (" " + changeText) as NSString
                changeString.draw(
                    at: NSPoint(x: snap(x + textSize.width), y: textY),
                    withAttributes: [.font: Self.font, .foregroundColor: changeColor]
                )
            }
        }

        guard let image = cgContext.makeImage() else { return nil }
        renderedImages[entry] = image
        return image
    }
}
