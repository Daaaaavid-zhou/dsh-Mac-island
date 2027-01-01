import AppKit
import SwiftUI

/// 把真实封面压成液态玻璃的「随媒体」色板：主色决定深色底与高光，
/// 再从封面里挑选 2–3 个与主色相邻的协调色相做彩色雾团。
/// 只做色相迁移，明度维持在可读白字的范围；封面没有足够彩度时返回 nil，回落到月白。
@MainActor
enum MediaGlassTint {
    static func recipe(from image: NSImage) -> GlassTintRecipe? {
        guard let dominant = MediaController.dominantColor(of: image),
              let rgb = dominant.usingColorSpace(.sRGB) else { return nil }
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        guard saturation >= 0.12 else { return nil }

        let h = Double(hue)
        let s = Double(saturation)
        let bodyS = clamp(s * 0.86, 0.50, 0.78)
        let glowS = clamp(s * 0.72, 0.38, 0.62)
        let lightS = clamp(s * 0.46, 0.26, 0.42)
        let accentS = clamp(max(s * 0.94, 0.62), 0.56, 0.86)
        let companionHues = coverCompanionHues(from: image, baseHue: h)
        let companions = companionHues.enumerated().map { index, companionHue in
            hsb(companionHue, accentS, index == 1 ? 0.90 : 0.84)
        }

        return GlassTintRecipe(
            deep: hsb(h, bodyS + 0.05, 0.15),
            body: hsb(h, bodyS, 0.39),
            glow: hsb(h, glowS, 0.86),
            light: hsb(h, lightS, 1.0),
            companions: companions
        )
    }

    /// 32×32 色相直方图。只取主色两侧 ±90° 内的相邻色，避免把封面里互不相干的
    /// 撞色硬凑成彩虹。若封面本身接近单色，再由主色推导三个相邻色，保持同一色温。
    private static func coverCompanionHues(from image: NSImage, baseHue: Double) -> [Double] {
        let binCount = 36
        var histogram = [Double](repeating: 0, count: binCount)
        var rect = CGRect(origin: .zero, size: image.size)
        if let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            let side = 32
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            if let context = CGContext(
                data: &pixels, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                context.interpolationQuality = .low
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
                for index in stride(from: 0, to: pixels.count, by: 4) {
                    guard pixels[index + 3] >= 128 else { continue }
                    let r = Double(pixels[index]) / 255
                    let g = Double(pixels[index + 1]) / 255
                    let b = Double(pixels[index + 2]) / 255
                    let hi = max(r, max(g, b))
                    let lo = min(r, min(g, b))
                    let delta = hi - lo
                    let sat = hi > 0 ? delta / hi : 0
                    guard sat >= 0.18, hi >= 0.16, delta > 0 else { continue }
                    var hue: Double
                    if hi == r {
                        hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
                    } else if hi == g {
                        hue = (b - r) / delta + 2
                    } else {
                        hue = (r - g) / delta + 4
                    }
                    hue /= 6
                    if hue < 0 { hue += 1 }
                    let weight = (0.30 + sat) * (0.30 + hi * 0.70)
                    let bin = min(binCount - 1, max(0, Int(hue * Double(binCount))))
                    histogram[bin] += weight
                }
            }
        }

        let total = histogram.reduce(0, +)
        var scored: [(hue: Double, weight: Double, raw: Double)] = []
        if total > 0 {
            for bin in 0..<binCount {
                let left = histogram[(bin + binCount - 1) % binCount]
                let right = histogram[(bin + 1) % binCount]
                let center = (Double(bin) + 0.5) / Double(binCount)
                addCandidate(
                    hue: center,
                    weight: histogram[bin] + (left + right) * 0.42,
                    raw: histogram[bin],
                    baseHue: baseHue,
                    total: total,
                    into: &scored
                )
            }
        }
        scored.sort { $0.weight > $1.weight }

        var picked: [Double] = []
        for candidate in scored {
            guard picked.count < 3 else { break }
            guard picked.allSatisfy({ circularDistance($0, candidate.hue) >= 0.052 }) else { continue }
            picked.append(candidate.hue)
        }

        // 单色或近似单色封面：沿主色两侧补足，仍然保持同一色系的协和渐变。
        let fallbackOffsets = [-0.115, 0.074, -0.060, 0.132, 0.028]
        for offset in fallbackOffsets where picked.count < 3 {
            let hue = normalise(baseHue + offset)
            guard circularDistance(hue, baseHue) >= 0.040 else { continue }
            guard picked.allSatisfy({ circularDistance($0, hue) >= 0.050 }) else { continue }
            picked.append(hue)
        }
        return picked.sorted { signedDelta($0, baseHue) < signedDelta($1, baseHue) }
    }

    private static func addCandidate(
        hue: Double,
        weight: Double,
        raw: Double,
        baseHue: Double,
        total: Double,
        into scored: inout [(hue: Double, weight: Double, raw: Double)]
    ) {
        let distance = circularDistance(hue, baseHue)
        guard distance >= 0.038, distance <= 0.25 else { return }
        guard raw >= total * 0.012 else { return }
        scored.append((hue, weight, raw))
    }

    private static func normalise(_ hue: Double) -> Double {
        let value = hue.truncatingRemainder(dividingBy: 1)
        return value < 0 ? value + 1 : value
    }

    private static func circularDistance(_ a: Double, _ b: Double) -> Double {
        let raw = abs(normalise(a) - normalise(b))
        return min(raw, 1 - raw)
    }

    private static func signedDelta(_ hue: Double, _ base: Double) -> Double {
        var delta = normalise(hue) - normalise(base)
        if delta > 0.5 { delta -= 1 }
        if delta < -0.5 { delta += 1 }
        return delta
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, value))
    }

    private static func hsb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> Color {
        let color = NSColor(
            calibratedHue: CGFloat(normalise(hue)),
            saturation: CGFloat(clamp(saturation, 0, 1)),
            brightness: CGFloat(clamp(brightness, 0, 1)),
            alpha: 1
        )
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return Color(
            .sRGB,
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent)
        )
    }
}
