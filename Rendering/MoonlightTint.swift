import AppKit

/// Album colors for Moonlight Bloom, lifted in lightness so dark covers still glow clearly and stay readable.
struct MoonlightTint: Equatable {
    let textRed: Double
    let textGreen: Double
    let textBlue: Double

    let innerRed: Double
    let innerGreen: Double
    let innerBlue: Double

    let outerRed: Double
    let outerGreen: Double
    let outerBlue: Double

    var textColor: NSColor {
        NSColor(srgbRed: textRed, green: textGreen, blue: textBlue, alpha: 1.0)
    }

    var innerGlowColor: NSColor {
        NSColor(srgbRed: innerRed, green: innerGreen, blue: innerBlue, alpha: 1.0)
    }

    var outerGlowColor: NSColor {
        NSColor(srgbRed: outerRed, green: outerGreen, blue: outerBlue, alpha: 1.0)
    }

    static func fromPalette(_ palette: VibePalette) -> MoonlightTint? {
        fromPalette(primary: palette.primary, accent: palette.accent, monochrome: palette.isMonochrome)
    }

    /// Picks the more chromatic of primary and accent; returns nil for monochrome or low-saturation grey covers.
    static func fromPalette(primary: NSColor, accent: NSColor, monochrome: Bool) -> MoonlightTint? {
        if monochrome { return nil }

        let p = rgbToHsl(primary)
        let a = rgbToHsl(accent)
        let chosen = (a.s > p.s + 0.15) ? a : p
        if chosen.s < 0.12 { return nil }

        let sat = min(0.85, max(0.45, chosen.s))
        let text = hslToRgb(h: chosen.h, s: sat * 0.55, l: 0.90)
        let inner = hslToRgb(h: chosen.h, s: sat, l: 0.80)
        let outer = hslToRgb(h: chosen.h, s: sat, l: 0.68)

        return MoonlightTint(
            textRed: text.r, textGreen: text.g, textBlue: text.b,
            innerRed: inner.r, innerGreen: inner.g, innerBlue: inner.b,
            outerRed: outer.r, outerGreen: outer.g, outerBlue: outer.b
        )
    }

    private static func rgbToHsl(_ color: NSColor) -> (h: Double, s: Double, l: Double) {
        let c = color.usingColorSpace(.sRGB) ?? color
        let r = Double(c.redComponent)
        let g = Double(c.greenComponent)
        let b = Double(c.blueComponent)
        let maxV = max(r, g, b)
        let minV = min(r, g, b)
        let l = (maxV + minV) * 0.5
        let d = maxV - minV
        if d < 1e-6 { return (0.0, 0.0, l) }

        let s = l > 0.5 ? d / (2.0 - maxV - minV) : d / (maxV + minV)
        let h: Double
        if maxV == r {
            h = ((g - b) / d) + (g < b ? 6.0 : 0.0)
        } else if maxV == g {
            h = ((b - r) / d) + 2.0
        } else {
            h = ((r - g) / d) + 4.0
        }
        return (h / 6.0, s, l)
    }

    private static func hslToRgb(h: Double, s: Double, l: Double) -> (r: Double, g: Double, b: Double) {
        let q = l < 0.5 ? l * (1.0 + s) : l + s - (l * s)
        let p = (2.0 * l) - q
        return (
            channel(p: p, q: q, t: h + (1.0 / 3.0)),
            channel(p: p, q: q, t: h),
            channel(p: p, q: q, t: h - (1.0 / 3.0))
        )
    }

    private static func channel(p: Double, q: Double, t rawT: Double) -> Double {
        var t = rawT
        if t < 0.0 { t += 1.0 }
        if t > 1.0 { t -= 1.0 }
        let v: Double
        if t < 1.0 / 6.0 {
            v = p + ((q - p) * 6.0 * t)
        } else if t < 0.5 {
            v = q
        } else if t < 2.0 / 3.0 {
            v = p + ((q - p) * ((2.0 / 3.0) - t) * 6.0)
        } else {
            v = p
        }
        return min(1.0, max(0.0, v))
    }
}
