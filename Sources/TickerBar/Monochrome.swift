import AppKit

/// Converts colored artwork to a foreground alpha mask before menu-bar tinting.
/// Single-tone artwork retains its alpha. For filled logos, tone clustering
/// separates foreground detail from colors occupying the outer boundary.
enum Monochrome {
    static let cache = NSCache<NSData, NSImage>()
    static func image(from data: Data, inverted: Bool = false) -> NSImage? {
        let key = (data + Data([inverted ? 1 : 0])) as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard let source = NSImage(data: data), source.size.width > 0, source.size.height > 0 else { return nil }
        var proposed = NSRect(origin: .zero, size: source.size)
        guard let cg = source.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        let scale = min(1, 256 / CGFloat(max(cg.width, cg.height)))
        let width = max(1, Int(CGFloat(cg.width) * scale))
        let height = max(1, Int(CGFloat(cg.height) * scale))
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let success = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard success else { return nil }
        let count = width * height
        var tones = [Int](repeating: 0, count: count)
        var histogram = [Double](repeating: 0, count: 256)
        for p in 0..<count {
            let i = p * 4, alpha = Double(rgba[i + 3]) / 255
            guard alpha > 0.04 else { continue }
            let luminance = (0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])) / alpha
            tones[p] = min(255, max(0, Int(luminance.rounded())))
            histogram[tones[p]] += alpha
        }
        let total = histogram.reduce(0, +)
        guard total > 0 else { return source }
        let occupied = histogram.indices.filter { histogram[$0] > 0 }
        let minimum = Double(occupied.first ?? 0), maximum = Double(occupied.last ?? 255)
        var centers = [minimum, (minimum + maximum) / 2, maximum]
        func nearest(_ value: Double) -> Int {
            centers.indices.min(by: { abs(centers[$0] - value) < abs(centers[$1] - value) })!
        }
        for _ in 0..<12 {
            var sums = [Double](repeating: 0, count: 3), weights = sums
            for tone in occupied {
                let cluster = nearest(Double(tone))
                sums[cluster] += Double(tone) * histogram[tone]
                weights[cluster] += histogram[tone]
            }
            for c in centers.indices where weights[c] > 0 { centers[c] = sums[c] / weights[c] }
        }
        var weights = [Double](repeating: 0, count: 3)
        var boundary = weights
        for tone in occupied { weights[nearest(Double(tone))] += histogram[tone] }
        let active = centers.indices.filter { weights[$0] / total > 0.025 }
        let separate = active.count > 1 && (active.map { centers[$0] }.max()! - active.map { centers[$0] }.min()!) > 35
        if separate {
            for y in 0..<height {
                for x in 0..<width {
                    let p = y * width + x
                    guard rgba[p * 4 + 3] > 128 else { continue }
                    let edge = x == 0 || y == 0 || x == width - 1 || y == height - 1 ||
                        rgba[(p - 1) * 4 + 3] < 128 || rgba[(p + 1) * 4 + 3] < 128 ||
                        rgba[(p - width) * 4 + 3] < 128 || rgba[(p + width) * 4 + 3] < 128
                    if edge { boundary[nearest(Double(tones[p]))] += 1 }
                }
            }
        }
        // Interior detail has less contact with the image's outer contour.
        let foreground = active.min {
            let left = boundary[$0] / max(1, weights[$0])
            let right = boundary[$1] / max(1, weights[$1])
            return abs(left - right) < 0.0001 ? weights[$0] < weights[$1] : left < right
        } ?? 0
        for p in 0..<count {
            let i = p * 4
            if separate {
                let tone = Double(tones[p])
                let foregroundDistance = abs(tone - centers[foreground])
                let backgroundDistance = active.filter { $0 != foreground }.map { abs(tone - centers[$0]) }.min() ?? 255
                let mask = min(1, max(0, 0.5 + (backgroundDistance - foregroundDistance) / 24))
                rgba[i + 3] = UInt8((Double(rgba[i + 3]) * (inverted ? 1 - mask : mask)).rounded())
            }
            rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let result = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = NSImage(cgImage: result, size: NSSize(width: width, height: height))
        cache.countLimit = 64
        cache.setObject(image, forKey: key)
        return image
    }
}
