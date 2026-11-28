import AppKit
import CoreGraphics

struct VibePalette {
    var primary: NSColor = NSColor(srgbRed: 0xA1 / 255.0, green: 0xA1 / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
    var secondary: NSColor = NSColor(srgbRed: 0x52 / 255.0, green: 0x52 / 255.0, blue: 0x5B / 255.0, alpha: 1.0)
    var accent: NSColor = NSColor(srgbRed: 0x71 / 255.0, green: 0x71 / 255.0, blue: 0x7A / 255.0, alpha: 1.0)
    var highlight: NSColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
    var darkAnchor: NSColor = NSColor(srgbRed: 0x07 / 255.0, green: 0x08 / 255.0, blue: 0x0B / 255.0, alpha: 1.0)
    var colors: [NSColor] = []
    var isMonochrome: Bool = false

    static func `default`() -> VibePalette {
        var p = VibePalette()
        p.isMonochrome = true
        p.colors = [p.primary, p.secondary, p.accent, p.highlight, p.darkAnchor]
        return p
    }
}

struct ThemedLyricColors {
    var activeColor: NSColor = .white
    var inactiveColor: NSColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0x59 / 255.0)
    var accentGlowColor: NSColor = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)

    static func defaultWhite() -> ThemedLyricColors {
        ThemedLyricColors(
            activeColor: .white,
            inactiveColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0x66 / 255.0),
            accentGlowColor: NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD8 / 255.0, alpha: 1.0)
        )
    }
}

enum ColorExtractor {
    private final class ColorBucket {
        var count: Int = 0
        var sumR: Int = 0
        var sumG: Int = 0
        var sumB: Int = 0
        var saturationSum: Double = 0
        var brightnessSum: Double = 0
    }

    private struct ScoredColor {
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let score: Double
        let saturation: Double
        let brightness: Double

        var nsColor: NSColor {
            NSColor(srgbRed: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: 1.0)
        }
    }

    static func extractDominantColor(from image: NSImage?) -> NSColor {
        extractPalette(from: image).primary
    }

    static func extractPalette(from image: NSImage?) -> VibePalette {
        guard let image = image,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .default()
        }

        let targetSize = 48
        let strideBytes = targetSize * 4
        var pixels = [UInt8](repeating: 0, count: targetSize * strideBytes)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &pixels,
            width: targetSize,
            height: targetSize,
            bitsPerComponent: 8,
            bytesPerRow: strideBytes,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return .default()
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetSize, height: targetSize))

        var buckets: [Int: ColorBucket] = [:]
        var darkAnchorR: UInt8 = 0x0C, darkAnchorG: UInt8 = 0x0F, darkAnchorB: UInt8 = 0x18
        var darkestBrightness = 1.0

        var brightnessValues: [Double] = []
        brightnessValues.reserveCapacity(targetSize * targetSize)
        var totalR = 0.0, totalG = 0.0, totalB = 0.0
        var totalPixels = 0
        var chromaticPixelCount = 0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = pixels[i]
            let g = pixels[i + 1]
            let b = pixels[i + 2]

            let rf = Double(r) / 255.0
            let gf = Double(g) / 255.0
            let bf = Double(b) / 255.0

            let luminance = 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
            brightnessValues.append(luminance)
            totalR += Double(r)
            totalG += Double(g)
            totalB += Double(b)
            totalPixels += 1

            let maxC = max(rf, max(gf, bf))
            let minC = min(rf, min(gf, bf))
            let delta = maxC - minC
            let lightness = (maxC + minC) / 2.0

            let vHsv = maxC
            let sHsv = maxC > 0.0001 ? (delta / maxC) : 0.0

            let isColorful = (sHsv >= 0.22 && vHsv >= 0.22 && !(sHsv < 0.25 && vHsv > 0.85))
            if isColorful {
                chromaticPixelCount += 1
            }

            if lightness >= 0.04 && lightness <= 0.22 && lightness < darkestBrightness {
                darkestBrightness = lightness
                darkAnchorR = r; darkAnchorG = g; darkAnchorB = b
            }

            if !isColorful { continue }

            let qr = (Int(r) >> 3) & 0x1F
            let qg = (Int(g) >> 3) & 0x1F
            let qb = (Int(b) >> 3) & 0x1F
            let key = (qr << 10) | (qg << 5) | qb

            let bucket = buckets[key] ?? {
                let b = ColorBucket()
                buckets[key] = b
                return b
            }()
            bucket.count += 1
            bucket.sumR += Int(r)
            bucket.sumG += Int(g)
            bucket.sumB += Int(b)
            bucket.saturationSum += sHsv
            bucket.brightnessSum += lightness
        }

        let chromaticRatio = totalPixels > 0 ? Double(chromaticPixelCount) / Double(totalPixels) : 0.0
        if totalPixels == 0 || chromaticRatio < 0.08 || buckets.isEmpty {
            return generateMonochromeGlassPalette(
                brightnessValues: brightnessValues,
                totalR: totalR, totalG: totalG, totalB: totalB,
                totalPixels: totalPixels
            )
        }

        let scoredList: [ScoredColor] = buckets.values.map { b in
            let c = b.count
            let avgR = UInt8(b.sumR / c)
            let avgG = UInt8(b.sumG / c)
            let avgB = UInt8(b.sumB / c)
            let avgSat = b.saturationSum / Double(c)
            let avgBri = b.brightnessSum / Double(c)
            let lightWeight = (avgBri >= 0.15 && avgBri <= 0.88) ? 1.0 : 0.6
            return ScoredColor(r: avgR, g: avgG, b: avgB, score: Double(c) * lightWeight, saturation: avgSat, brightness: avgBri)
        }.sorted { $0.score > $1.score }

        var selected: [(r: UInt8, g: UInt8, b: UInt8)] = []
        if let first = scoredList.first {
            selected.append((first.r, first.g, first.b))
        }

        for candidate in scoredList.dropFirst() {
            if selected.count >= 4 { break }
            let distinct = selected.allSatisfy { colorDistance(candidate.r, candidate.g, candidate.b, $0.r, $0.g, $0.b) >= 35.0 }
            if distinct {
                selected.append((candidate.r, candidate.g, candidate.b))
            }
        }

        while selected.count < 4 && !selected.isEmpty {
            let base = selected[0]
            let (h, s, l) = rgbToHsl(r: base.r, g: base.g, b: base.b)
            let newH = (h + 30.0 * Double(selected.count)).truncatingRemainder(dividingBy: 360.0)
            let newS = min(0.85, s * 1.15)
            let newL = min(0.74, max(0.40, l + (selected.count % 2 == 0 ? 0.08 : -0.08)))
            let rgb = hslToRgbComponents(h: newH, s: newS, l: newL)
            selected.append(rgb)
        }

        let (p0H, p0S, p0L) = rgbToHsl(r: selected[0].r, g: selected[0].g, b: selected[0].b)
        selected[0] = hslToRgbComponents(
            h: p0H,
            s: min(0.85, p0S * 1.15),
            l: min(0.74, max(0.62, p0L))
        )

        var darkAnchor = makeColor(darkAnchorR, darkAnchorG, darkAnchorB)
        if darkestBrightness >= 0.9 {
            darkAnchor = makeColor(selected[0].r / 6, selected[0].g / 6, selected[0].b / 6)
        }

        let c0 = makeColor(selected[0].r, selected[0].g, selected[0].b)
        let c1 = makeColor(selected[1].r, selected[1].g, selected[1].b)
        let c2 = makeColor(selected[2].r, selected[2].g, selected[2].b)
        let c3 = makeColor(selected[3].r, selected[3].g, selected[3].b)

        return VibePalette(
            primary: c0,
            secondary: c1,
            accent: c2,
            highlight: c3,
            darkAnchor: darkAnchor,
            colors: [c0, c1, c2, c3, darkAnchor],
            isMonochrome: false
        )
    }

    private static func generateMonochromeGlassPalette(
        brightnessValues: [Double],
        totalR: Double, totalG: Double, totalB: Double,
        totalPixels: Int
    ) -> VibePalette {
        if brightnessValues.isEmpty || totalPixels == 0 {
            let p0 = makeColor(0x7A, 0x82, 0x90)
            let p1 = makeColor(0x24, 0x28, 0x30)
            let p2 = makeColor(0x43, 0x4A, 0x56)
            let p3 = makeColor(0xB8, 0xC0, 0xCC)
            let p4 = makeColor(0x10, 0x12, 0x16)
            return VibePalette(primary: p0, secondary: p1, accent: p2, highlight: p3, darkAnchor: p4, colors: [p0, p1, p2, p3, p4], isMonochrome: true)
        }

        let sorted = brightnessValues.sorted()
        func percentile(_ pct: Double) -> Double {
            let idx = max(0, min(sorted.count - 1, Int(pct * Double(sorted.count - 1))))
            return sorted[idx]
        }

        let pAnchor = percentile(0.08)
        let pCharcoal = percentile(0.28)
        let pSlate = percentile(0.50)
        let pSilver = percentile(0.75)
        let pMist = percentile(0.92)

        let avgR = totalR / Double(totalPixels)
        let avgG = totalG / Double(totalPixels)
        let avgB = totalB / Double(totalPixels)
        let maxCh = max(avgR, max(avgG, avgB))

        var rRatio = 1.0, gRatio = 1.08, bRatio = 1.22
        if maxCh > 12.0 {
            rRatio = 0.5 * rRatio + 0.5 * (avgR / maxCh * 1.1)
            gRatio = 0.5 * gRatio + 0.5 * (avgG / maxCh * 1.1)
            bRatio = 0.5 * bRatio + 0.5 * (avgB / maxCh * 1.2)
        }

        func createTone(_ lum: Double, _ refR: UInt8, _ refG: UInt8, _ refB: UInt8) -> NSColor {
            let refLum = (Double(refR) * 0.2126 + Double(refG) * 0.7152 + Double(refB) * 0.0722) / 255.0
            let targetLum = 0.45 * refLum + 0.55 * lum
            let r = UInt8(max(12, min(248, Int(round(targetLum * 255.0 * (rRatio / 1.15))))))
            let g = UInt8(max(14, min(250, Int(round(targetLum * 255.0 * (gRatio / 1.15))))))
            let b = UInt8(max(18, min(255, Int(round(targetLum * 255.0 * (bRatio / 1.15))))))
            return makeColor(r, g, b)
        }

        let darkObsidian = createTone(min(0.12, pAnchor), 0x10, 0x12, 0x16)
        let charcoal = createTone(min(0.30, max(0.16, pCharcoal)), 0x24, 0x28, 0x30)
        let slate = createTone(min(0.50, max(0.30, pSlate)), 0x43, 0x4A, 0x56)
        let silverGrey = createTone(min(0.75, max(0.52, pSilver)), 0x7A, 0x82, 0x90)
        let softMist = createTone(min(0.96, max(0.76, pMist)), 0xB8, 0xC0, 0xCC)

        return VibePalette(
            primary: silverGrey,
            secondary: charcoal,
            accent: slate,
            highlight: softMist,
            darkAnchor: darkObsidian,
            colors: [silverGrey, charcoal, slate, softMist, darkObsidian],
            isMonochrome: true
        )
    }

    static func computeThemedLyricColors(palette: VibePalette, enabled: Bool) -> ThemedLyricColors {
        if !enabled {
            return .defaultWhite()
        }

        if palette.isMonochrome {
            return ThemedLyricColors(
                activeColor: .white,
                inactiveColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.46),
                accentGlowColor: makeColor(0xD4, 0xD4, 0xD8)
            )
        }

        let (hue, sat, light) = rgbToHsl(color: palette.primary)
        let activeSat = min(0.85, sat * 1.15)
        let activeLightness = min(0.82, max(0.70, light))
        let activeColor = hslToRgb(h: hue, s: activeSat, l: activeLightness, alpha: 1.0)
        // Slightly higher alpha than sRGB-blended WPF 0.35 so linear-light CoreAnimation unsung words stay legible
        let inactiveColor = activeColor.withAlphaComponent(0.46)
        let glowColor = hslToRgb(h: hue, s: activeSat, l: 0.65, alpha: 1.0)

        return ThemedLyricColors(
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            accentGlowColor: glowColor
        )
    }

    /// Bakes a 48x48 3-pass box-blurred and saturation-boosted (1.25x) ambient backdrop image.
    static func bakeAmbientBackdrop(from image: NSImage?) -> NSImage? {
        guard let image = image,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let w = 48
        let h = 48
        let strideBytes = w * 4
        var buffer1 = [UInt8](repeating: 0, count: h * strideBytes)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &buffer1,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: strideBytes,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var buffer2 = [UInt8](repeating: 0, count: buffer1.count)
        let radius = 6
        boxBlur(src: &buffer1, dst: &buffer2, w: w, h: h, r: radius)
        boxBlur(src: &buffer2, dst: &buffer1, w: w, h: h, r: radius)
        boxBlur(src: &buffer1, dst: &buffer2, w: w, h: h, r: radius)

        for i in stride(from: 0, to: buffer2.count, by: 4) {
            let r = Double(buffer2[i])
            let g = Double(buffer2[i + 1])
            let b = Double(buffer2[i + 2])
            let lum = (0.299 * r) + (0.587 * g) + (0.114 * b)
            buffer2[i] = UInt8(max(0, min(255, Int(lum + ((r - lum) * 1.25)))))
            buffer2[i + 1] = UInt8(max(0, min(255, Int(lum + ((g - lum) * 1.25)))))
            buffer2[i + 2] = UInt8(max(0, min(255, Int(lum + ((b - lum) * 1.25)))))
            buffer2[i + 3] = 255
        }

        let data = Data(buffer2)
        guard let provider = CGDataProvider(data: data as CFData),
              let outCG = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: strideBytes,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }

        return NSImage(cgImage: outCG, size: NSSize(width: w, height: h))
    }

    private static func boxBlur(src: inout [UInt8], dst: inout [UInt8], w: Int, h: Int, r: Int) {
        for y in 0..<h {
            let rowStart = y * w * 4
            for x in 0..<w {
                var rSum = 0, gSum = 0, bSum = 0, count = 0
                for k in -r...r {
                    let px = max(0, min(w - 1, x + k))
                    let idx = rowStart + (px * 4)
                    rSum += Int(src[idx])
                    gSum += Int(src[idx + 1])
                    bSum += Int(src[idx + 2])
                    count += 1
                }
                let outIdx = rowStart + (x * 4)
                dst[outIdx] = UInt8(rSum / count)
                dst[outIdx + 1] = UInt8(gSum / count)
                dst[outIdx + 2] = UInt8(bSum / count)
                dst[outIdx + 3] = 255
            }
        }
    }

    static func rgbToHsl(color: NSColor) -> (h: Double, s: Double, l: Double) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = Double(srgb.redComponent)
        let g = Double(srgb.greenComponent)
        let b = Double(srgb.blueComponent)
        return rgbToHslFloat(r: r, g: g, b: b)
    }

    static func rgbToHsl(r: UInt8, g: UInt8, b: UInt8) -> (h: Double, s: Double, l: Double) {
        rgbToHslFloat(r: Double(r) / 255.0, g: Double(g) / 255.0, b: Double(b) / 255.0)
    }

    private static func rgbToHslFloat(r: Double, g: Double, b: Double) -> (h: Double, s: Double, l: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        var h = 0.0
        var s = 0.0
        let l = (maxC + minC) / 2.0

        if delta > 0.00001 {
            s = l > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC)
            if abs(maxC - r) < 0.0001 {
                h = (g - b) / delta + (g < b ? 6.0 : 0.0)
            } else if abs(maxC - g) < 0.0001 {
                h = (b - r) / delta + 2.0
            } else {
                h = (r - g) / delta + 4.0
            }
            h /= 6.0
        }
        return (h * 360.0, s, l)
    }

    static func hslToRgb(h: Double, s: Double, l: Double, alpha: CGFloat = 1.0) -> NSColor {
        let (r, g, b) = hslToRgbComponents(h: h, s: s, l: l)
        return NSColor(srgbRed: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: alpha)
    }

    static func hslToRgbComponents(h: Double, s: Double, l: Double) -> (r: UInt8, g: UInt8, b: UInt8) {
        let hh = ((h.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let ss = max(0.0, min(1.0, s))
        let ll = max(0.0, min(1.0, l))

        let c = (1.0 - abs(2.0 * ll - 1.0)) * ss
        let x = c * (1.0 - abs(((hh / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = ll - c / 2.0

        var r = 0.0, g = 0.0, b = 0.0
        if hh < 60 { r = c; g = x }
        else if hh < 120 { r = x; g = c }
        else if hh < 180 { g = c; b = x }
        else if hh < 240 { g = x; b = c }
        else if hh < 300 { r = x; b = c }
        else { r = c; b = x }

        let red = UInt8(max(0, min(255, Int(round((r + m) * 255.0)))))
        let green = UInt8(max(0, min(255, Int(round((g + m) * 255.0)))))
        let blue = UInt8(max(0, min(255, Int(round((b + m) * 255.0)))))
        return (red, green, blue)
    }

    private static func makeColor(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> NSColor {
        NSColor(srgbRed: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, alpha: 1.0)
    }

    private static func colorDistance(_ r1: UInt8, _ g1: UInt8, _ b1: UInt8, _ r2: UInt8, _ g2: UInt8, _ b2: UInt8) -> Double {
        let dr = (Double(r1) - Double(r2)) * 0.30
        let dg = (Double(g1) - Double(g2)) * 0.59
        let db = (Double(b1) - Double(b2)) * 0.11
        return sqrt(dr * dr + dg * dg + db * db)
    }
}
