import Foundation

/// An sRGB color. Components are finite and clamped to 0...1.
struct ColorSample: Equatable, Hashable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let black = ColorSample(red: 0, green: 0, blue: 0, alpha: 1)!
    static let white = ColorSample(red: 1, green: 1, blue: 1, alpha: 1)!

    init?(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        let channels = [red, green, blue, alpha]
        guard channels.allSatisfy(\.isFinite) else { return nil }
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    /// Snaps each channel to an 8-bit value so copied HEX matches the stored color.
    func quantized() -> ColorSample {
        func byte(_ value: Double) -> Double {
            (min(max(value, 0), 1) * 255).rounded() / 255
        }
        return ColorSample(
            red: byte(red),
            green: byte(green),
            blue: byte(blue),
            alpha: byte(alpha)
        )!
    }

    func composited(over background: ColorSample) -> ColorSample {
        let coverage = alpha
        return ColorSample(
            red: red * coverage + background.red * (1 - coverage),
            green: green * coverage + background.green * (1 - coverage),
            blue: blue * coverage + background.blue * (1 - coverage),
            alpha: 1
        )!
    }

    func contrast(against background: ColorSample) -> ContrastReading {
        let foreground = composited(over: background)
        let ratio = ColorMetrics.contrastRatio(foreground, background)
        return ContrastReading(ratio: ratio, level: ContrastLevel(ratio: ratio))
    }

    var identity: String {
        ColorTextCodec.hex(self, uppercase: true)
    }
}

enum ContrastLevel: Equatable, Sendable {
    case aaa
    case aa
    case largeText
    case insufficient

    init(ratio: Double) {
        if ratio >= 7 {
            self = .aaa
        } else if ratio >= 4.5 {
            self = .aa
        } else if ratio >= 3 {
            self = .largeText
        } else {
            self = .insufficient
        }
    }
}

struct ContrastReading: Equatable, Sendable {
    var ratio: Double
    var level: ContrastLevel
}

enum ColorFormat: String, Codable, CaseIterable, Equatable, Sendable {
    case hex
    case rgb
    case hsl
    case hsb

    var title: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .hsb: "HSB"
        }
    }
}

enum ColorMetrics {
    static func contrastRatio(_ lhs: ColorSample, _ rhs: ColorSample) -> Double {
        let lighter = max(relativeLuminance(lhs), relativeLuminance(rhs))
        let darker = min(relativeLuminance(lhs), relativeLuminance(rhs))
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func relativeLuminance(_ sample: ColorSample) -> Double {
        0.2126 * linearize(sample.red)
            + 0.7152 * linearize(sample.green)
            + 0.0722 * linearize(sample.blue)
    }

    static func lab(red: Double, green: Double, blue: Double) -> (l: Double, a: Double, b: Double) {
        let linearRed = linearize(red)
        let linearGreen = linearize(green)
        let linearBlue = linearize(blue)
        let x = (0.4124564 * linearRed + 0.3575761 * linearGreen + 0.1804375 * linearBlue) / 0.95047
        let y = 0.2126729 * linearRed + 0.7151522 * linearGreen + 0.0721750 * linearBlue
        let z = (0.0193339 * linearRed + 0.1191920 * linearGreen + 0.9503041 * linearBlue) / 1.08883
        let fx = labPivot(x)
        let fy = labPivot(y)
        let fz = labPivot(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    static func deltaE(
        _ lhs: (l: Double, a: Double, b: Double),
        _ rhs: (l: Double, a: Double, b: Double)
    ) -> Double {
        let dl = lhs.l - rhs.l
        let da = lhs.a - rhs.a
        let db = lhs.b - rhs.b
        return (dl * dl + da * da + db * db).squareRoot()
    }

    static func hsl(from sample: ColorSample) -> (h: Double, s: Double, l: Double) {
        let maxChannel = max(sample.red, sample.green, sample.blue)
        let minChannel = min(sample.red, sample.green, sample.blue)
        let lightness = (maxChannel + minChannel) / 2
        let delta = maxChannel - minChannel
        guard delta > 0 else { return (0, 0, lightness) }
        let saturation = lightness > 0.5
            ? delta / (2 - maxChannel - minChannel)
            : delta / (maxChannel + minChannel)
        return (hue(sample: sample, delta: delta, maxChannel: maxChannel), saturation, lightness)
    }

    static func hsb(from sample: ColorSample) -> (h: Double, s: Double, b: Double) {
        let maxChannel = max(sample.red, sample.green, sample.blue)
        let minChannel = min(sample.red, sample.green, sample.blue)
        let delta = maxChannel - minChannel
        let saturation = maxChannel == 0 ? 0 : delta / maxChannel
        guard delta > 0 else { return (0, saturation, maxChannel) }
        return (hue(sample: sample, delta: delta, maxChannel: maxChannel), saturation, maxChannel)
    }

    static func sample(hue: Double, saturation: Double, lightness: Double, alpha: Double) -> ColorSample? {
        let wrappedHue = positiveRemainder(hue, 1)
        let sat = min(max(saturation, 0), 1)
        let light = min(max(lightness, 0), 1)
        if sat == 0 {
            return ColorSample(red: light, green: light, blue: light, alpha: alpha)
        }
        let q = light < 0.5 ? light * (1 + sat) : light + sat - light * sat
        let p = 2 * light - q
        return ColorSample(
            red: hueChannel(p, q, wrappedHue + 1.0 / 3.0),
            green: hueChannel(p, q, wrappedHue),
            blue: hueChannel(p, q, wrappedHue - 1.0 / 3.0),
            alpha: alpha
        )
    }

    static func sampleHSB(hue: Double, saturation: Double, brightness: Double, alpha: Double) -> ColorSample? {
        let wrappedHue = positiveRemainder(hue, 1) * 6
        let sat = min(max(saturation, 0), 1)
        let value = min(max(brightness, 0), 1)
        let sector = Int(wrappedHue)
        let fraction = wrappedHue - Double(sector)
        let p = value * (1 - sat)
        let q = value * (1 - sat * fraction)
        let t = value * (1 - sat * (1 - fraction))
        let channels: (Double, Double, Double)
        switch sector {
        case 0: channels = (value, t, p)
        case 1: channels = (q, value, p)
        case 2: channels = (p, value, t)
        case 3: channels = (p, q, value)
        case 4: channels = (t, p, value)
        default: channels = (value, p, q)
        }
        return ColorSample(red: channels.0, green: channels.1, blue: channels.2, alpha: alpha)
    }

    private static func linearize(_ channel: Double) -> Double {
        let value = min(max(channel, 0), 1)
        if value <= 0.04045 {
            return value / 12.92
        }
        return pow((value + 0.055) / 1.055, 2.4)
    }

    private static func labPivot(_ component: Double) -> Double {
        let delta = 6.0 / 29.0
        if component > pow(delta, 3) {
            return pow(component, 1.0 / 3.0)
        }
        return component / (3 * delta * delta) + 4.0 / 29.0
    }

    private static func hue(sample: ColorSample, delta: Double, maxChannel: Double) -> Double {
        let raw: Double
        if maxChannel == sample.red {
            raw = (sample.green - sample.blue) / delta
        } else if maxChannel == sample.green {
            raw = (sample.blue - sample.red) / delta + 2
        } else {
            raw = (sample.red - sample.green) / delta + 4
        }
        return positiveRemainder(raw, 6) / 6
    }

    private static func hueChannel(_ p: Double, _ q: Double, _ t: Double) -> Double {
        let wrapped = positiveRemainder(t, 1)
        if wrapped < 1.0 / 6.0 { return p + (q - p) * 6 * wrapped }
        if wrapped < 0.5 { return q }
        if wrapped < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - wrapped) * 6 }
        return p
    }

    private static func positiveRemainder(_ value: Double, _ divisor: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }
}

/// Formats and parses color text that is copied into code. Decimal points stay
/// in the POSIX form so a value remains valid CSS on every Mac language.
enum ColorTextCodec {
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func string(for sample: ColorSample, format: ColorFormat, uppercaseHex: Bool) -> String {
        let color = sample.quantized()
        switch format {
        case .hex:
            return hex(color, uppercase: uppercaseHex)
        case .rgb:
            return function(
                "rgb",
                "rgba",
                channels: [byte(color.red), byte(color.green), byte(color.blue)].map(String.init),
                alpha: color.alpha
            )
        case .hsl:
            let hsl = ColorMetrics.hsl(from: color)
            return function(
                "hsl",
                "hsla",
                channels: [hueDegrees(hsl.h), percent(hsl.s), percent(hsl.l)],
                alpha: color.alpha
            )
        case .hsb:
            let hsb = ColorMetrics.hsb(from: color)
            return function(
                "hsb",
                "hsba",
                channels: [hueDegrees(hsb.h), percent(hsb.s), percent(hsb.b)],
                alpha: color.alpha
            )
        }
    }

    static func hex(_ sample: ColorSample, uppercase: Bool) -> String {
        let color = sample.quantized()
        var text = String(
            format: "#%02X%02X%02X",
            locale: posix,
            byte(color.red),
            byte(color.green),
            byte(color.blue)
        )
        if byte(color.alpha) < 255 {
            text += String(format: "%02X", locale: posix, byte(color.alpha))
        }
        return uppercase ? text : text.lowercased()
    }

    static func parse(_ text: String) -> ColorSample? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let sample = parseFunction(trimmed) ?? parseHex(trimmed) ?? ColorNameCatalog.sample(named: trimmed) {
            return sample.quantized()
        }
        return nil
    }

    static func contrastText(_ ratio: Double, locale: Locale) -> String {
        let number = ratio.formatted(
            .number
                .locale(locale)
                .precision(.fractionLength(2))
        )
        return "\(number):1"
    }

    private static func function(_ opaque: String, _ translucent: String, channels: [String], alpha: Double) -> String {
        let alphaByte = byte(alpha)
        if alphaByte >= 255 {
            return "\(opaque)(\(channels.joined(separator: ", ")))"
        }
        return "\(translucent)(\(channels.joined(separator: ", ")), \(alphaText(alpha)))"
    }

    private static func byte(_ channel: Double) -> Int {
        Int((min(max(channel, 0), 1) * 255).rounded())
    }

    private static func hueDegrees(_ hue: Double) -> String {
        String(Int((hue * 360).rounded()) % 360)
    }

    private static func percent(_ value: Double) -> String {
        "\(Int((min(max(value, 0), 1) * 100).rounded()))%"
    }

    private static func alphaText(_ alpha: Double) -> String {
        var text = String(format: "%.3f", locale: posix, alpha)
        while text.contains(".") && (text.hasSuffix("0") || text.hasSuffix(".")) {
            text.removeLast()
        }
        return text
    }

    private static func parseHex(_ text: String) -> ColorSample? {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.lowercased().hasPrefix("0x") { digits.removeFirst(2) }
        guard digits.allSatisfy(\.isHexDigit), [3, 4, 6, 8].contains(digits.count) else { return nil }
        let expanded: String
        if digits.count <= 4 {
            expanded = digits.map { "\($0)\($0)" }.joined()
        } else {
            expanded = digits
        }
        let values = stride(from: 0, to: expanded.count, by: 2).compactMap { offset -> Int? in
            let start = expanded.index(expanded.startIndex, offsetBy: offset)
            let end = expanded.index(start, offsetBy: 2)
            return Int(expanded[start..<end], radix: 16)
        }
        guard values.count == expanded.count / 2 else { return nil }
        let alpha = values.count == 4 ? Double(values[3]) / 255 : 1
        return ColorSample(
            red: Double(values[0]) / 255,
            green: Double(values[1]) / 255,
            blue: Double(values[2]) / 255,
            alpha: alpha
        )
    }

    private static func parseFunction(_ text: String) -> ColorSample? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let open = trimmed.firstIndex(of: "("), trimmed.hasSuffix(")") else { return nil }
        let name = String(trimmed[..<open])
        let bodyStart = trimmed.index(after: open)
        let bodyEnd = trimmed.index(before: trimmed.endIndex)
        let tokens = trimmed[bodyStart..<bodyEnd]
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .compactMap(parseToken)
        guard tokens.count == 3 || tokens.count == 4 else { return nil }
        let alpha = tokens.count == 4 ? unit(tokens[3], allowingByte: false) : 1
        guard let alpha else { return nil }
        switch name {
        case "rgb", "rgba":
            guard let red = unit(tokens[0], allowingByte: true),
                  let green = unit(tokens[1], allowingByte: true),
                  let blue = unit(tokens[2], allowingByte: true) else { return nil }
            return ColorSample(red: red, green: green, blue: blue, alpha: alpha)
        case "hsl", "hsla":
            guard let hue = hueFraction(tokens[0]),
                  let saturation = unit(tokens[1], allowingByte: false),
                  let lightness = unit(tokens[2], allowingByte: false) else { return nil }
            return ColorMetrics.sample(hue: hue, saturation: saturation, lightness: lightness, alpha: alpha)
        case "hsb", "hsba", "hsv", "hsva":
            guard let hue = hueFraction(tokens[0]),
                  let saturation = unit(tokens[1], allowingByte: false),
                  let brightness = unit(tokens[2], allowingByte: false) else { return nil }
            return ColorMetrics.sampleHSB(hue: hue, saturation: saturation, brightness: brightness, alpha: alpha)
        default:
            return nil
        }
    }

    private static func parseToken(_ raw: Substring) -> (value: Double, isPercent: Bool)? {
        var text = String(raw)
        let isPercent = text.hasSuffix("%")
        if isPercent { text.removeLast() }
        guard let value = Double(text), value.isFinite else { return nil }
        return (value, isPercent)
    }

    private static func hueFraction(_ token: (value: Double, isPercent: Bool)) -> Double? {
        let degrees = token.isPercent ? token.value / 100 * 360 : token.value
        guard degrees.isFinite else { return nil }
        let wrapped = degrees.truncatingRemainder(dividingBy: 360)
        return (wrapped < 0 ? wrapped + 360 : wrapped) / 360
    }

    /// Percent tokens and 0...1 values become unit components. RGB also accepts 0...255.
    private static func unit(_ token: (value: Double, isPercent: Bool), allowingByte: Bool) -> Double? {
        if token.isPercent {
            guard (0...100).contains(token.value) else { return nil }
            return token.value / 100
        }
        if (0...1).contains(token.value) {
            return token.value
        }
        if allowingByte, (0...255).contains(token.value) {
            return token.value / 255
        }
        if !allowingByte, (0...100).contains(token.value) {
            return token.value / 100
        }
        return nil
    }
}
