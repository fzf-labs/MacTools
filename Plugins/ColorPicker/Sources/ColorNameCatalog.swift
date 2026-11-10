import Foundation

struct ColorNameMatch: Equatable, Sendable {
    var id: String
    var englishName: String
    var localizedName: String
    var distance: Double
    var isExact: Bool
}

/// CSS Color Module Level 4 keywords, plus Chinese names for common colors.
/// `grey`, `aqua`, and `fuchsia` are accepted as aliases and are not separate matches.
enum ColorNameCatalog {
    struct Entry: Sendable {
        var id: String
        var sample: ColorSample
        var englishName: String
        var zhHans: String
        var zhHant: String
        var lab: (l: Double, a: Double, b: Double)
    }

    static let exactDistance = 2.0

    static func match(_ sample: ColorSample, locale: Locale) -> ColorNameMatch {
        let color = sample.quantized()
        let target = ColorMetrics.lab(red: color.red, green: color.green, blue: color.blue)
        var best = indexed[0]
        var bestDistance = Double.greatestFiniteMagnitude
        for entry in indexed {
            let distance = ColorMetrics.deltaE(target, entry.lab)
            if distance < bestDistance {
                best = entry
                bestDistance = distance
            }
        }
        return ColorNameMatch(
            id: best.id,
            englishName: best.englishName,
            localizedName: localizedName(best, locale: locale),
            distance: bestDistance,
            isExact: bestDistance < exactDistance
        )
    }

    static func sample(named text: String) -> ColorSample? {
        let key = normalize(text)
        if let id = aliases[key] {
            return byID[id]?.sample
        }
        return byID[key]?.sample ?? byName[key]
    }

    static func localizedName(for id: String, locale: Locale) -> String? {
        guard let entry = byID[id] else { return nil }
        return localizedName(entry, locale: locale)
    }

    private static func localizedName(_ entry: Entry, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier
        let script = locale.language.script?.identifier
        if language == "zh" {
            if script == "Hant" {
                if !entry.zhHant.isEmpty { return entry.zhHant }
                if !entry.zhHans.isEmpty { return entry.zhHans }
            } else if !entry.zhHans.isEmpty {
                return entry.zhHans
            }
        }
        return entry.englishName
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
    }

    private static let table = """
    aliceblue|F0F8FF|Alice Blue||
    antiquewhite|FAEBD7|Antique White||
    aquamarine|7FFFD4|Aquamarine||
    azure|F0FFFF|Azure|蔚蓝|蔚藍
    beige|F5F5DC|Beige|米色|米色
    bisque|FFE4C4|Bisque||
    black|000000|Black|黑|黑
    blanchedalmond|FFEBCD|Blanched Almond||
    blue|0000FF|Blue|蓝|藍
    blueviolet|8A2BE2|Blue Violet||
    brown|A52A2A|Brown|棕|棕
    burlywood|DEB887|Burlywood||
    cadetblue|5F9EA0|Cadet Blue||
    chartreuse|7FFF00|Chartreuse||
    chocolate|D2691E|Chocolate|巧克力|巧克力
    coral|FF7F50|Coral|珊瑚|珊瑚
    cornflowerblue|6495ED|Cornflower Blue|矢车菊蓝|矢車菊藍
    cornsilk|FFF8DC|Cornsilk||
    crimson|DC143C|Crimson|绯红|緋紅
    cyan|00FFFF|Cyan|青|青
    darkblue|00008B|Dark Blue|暗蓝|暗藍
    darkcyan|008B8B|Dark Cyan||
    darkgoldenrod|B8860B|Dark Goldenrod||
    darkgray|A9A9A9|Dark Gray|深灰|深灰
    darkgreen|006400|Dark Green|暗绿|暗綠
    darkkhaki|BDB76B|Dark Khaki||
    darkmagenta|8B008B|Dark Magenta||
    darkolivegreen|556B2F|Dark Olive Green||
    darkorange|FF8C00|Dark Orange|暗橙|暗橙
    darkorchid|9932CC|Dark Orchid||
    darkred|8B0000|Dark Red|暗红|暗紅
    darksalmon|E9967A|Dark Salmon||
    darkseagreen|8FBC8F|Dark Sea Green||
    darkslateblue|483D8B|Dark Slate Blue||
    darkslategray|2F4F4F|Dark Slate Gray||
    darkturquoise|00CED1|Dark Turquoise||
    darkviolet|9400D3|Dark Violet||
    deeppink|FF1493|Deep Pink|深粉|深粉
    deepskyblue|00BFFF|Deep Sky Blue|深天蓝|深天藍
    dimgray|696969|Dim Gray||
    dodgerblue|1E90FF|Dodger Blue|道奇蓝|道奇藍
    firebrick|B22222|Firebrick|耐火砖红|耐火磚紅
    floralwhite|FFFAF0|Floral White||
    forestgreen|228B22|Forest Green|森林绿|森林綠
    gainsboro|DCDCDC|Gainsboro||
    ghostwhite|F8F8FF|Ghost White||
    gold|FFD700|Gold|金|金
    goldenrod|DAA520|Goldenrod|金菊|金菊
    gray|808080|Gray|灰|灰
    green|008000|Green|绿|綠
    greenyellow|ADFF2F|Green Yellow||
    honeydew|F0FFF0|Honeydew||
    hotpink|FF69B4|Hot Pink|热粉|熱粉
    indianred|CD5C5C|Indian Red||
    indigo|4B0082|Indigo|靛蓝|靛藍
    ivory|FFFFF0|Ivory|象牙色|象牙色
    khaki|F0E68C|Khaki|卡其|卡其
    lavender|E6E6FA|Lavender|薰衣草|薰衣草
    lavenderblush|FFF0F5|Lavender Blush||
    lawngreen|7CFC00|Lawn Green|草坪绿|草坪綠
    lemonchiffon|FFFACD|Lemon Chiffon||
    lightblue|ADD8E6|Light Blue||
    lightcoral|F08080|Light Coral||
    lightcyan|E0FFFF|Light Cyan||
    lightgoldenrodyellow|FAFAD2|Light Goldenrod Yellow||
    lightgray|D3D3D3|Light Gray|浅灰|淺灰
    lightgreen|90EE90|Light Green||
    lightpink|FFB6C1|Light Pink||
    lightsalmon|FFA07A|Light Salmon||
    lightseagreen|20B2AA|Light Sea Green||
    lightskyblue|87CEFA|Light Sky Blue||
    lightslategray|778899|Light Slate Gray||
    lightsteelblue|B0C4DE|Light Steel Blue||
    lightyellow|FFFFE0|Light Yellow||
    lime|00FF00|Lime|酸橙|酸橙
    limegreen|32CD32|Lime Green|石灰绿|石灰綠
    linen|FAF0E6|Linen|亚麻|亞麻
    magenta|FF00FF|Magenta|品红|品紅
    maroon|800000|Maroon|栗色|栗色
    mediumaquamarine|66CDAA|Medium Aquamarine||
    mediumblue|0000CD|Medium Blue||
    mediumorchid|BA55D3|Medium Orchid||
    mediumpurple|9370DB|Medium Purple||
    mediumseagreen|3CB371|Medium Sea Green||
    mediumslateblue|7B68EE|Medium Slate Blue||
    mediumspringgreen|00FA9A|Medium Spring Green||
    mediumturquoise|48D1CC|Medium Turquoise||
    mediumvioletred|C71585|Medium Violet Red||
    midnightblue|191970|Midnight Blue|午夜蓝|午夜藍
    mintcream|F5FFFA|Mint Cream||
    mistyrose|FFE4E1|Misty Rose||
    moccasin|FFE4B5|Moccasin||
    navajowhite|FFDEAD|Navajo White||
    navy|000080|Navy|藏青|藏青
    oldlace|FDF5E6|Old Lace||
    olive|808000|Olive|橄榄|橄欖
    olivedrab|6B8E23|Olive Drab||
    orange|FFA500|Orange|橙|橙
    orangered|FF4500|Orange Red|橙红|橙紅
    orchid|DA70D6|Orchid|兰花紫|蘭花紫
    palegoldenrod|EEE8AA|Pale Goldenrod||
    palegreen|98FB98|Pale Green||
    paleturquoise|AFEEEE|Pale Turquoise||
    palevioletred|DB7093|Pale Violet Red||
    papayawhip|FFEFD5|Papaya Whip||
    peachpuff|FFDAB9|Peach Puff||
    peru|CD853F|Peru|秘鲁棕|秘魯棕
    pink|FFC0CB|Pink|粉|粉
    plum|DDA0DD|Plum|梅红|梅红
    powderblue|B0E0E6|Powder Blue||
    purple|800080|Purple|紫|紫
    rebeccapurple|663399|Rebecca Purple|丽贝卡紫|麗貝卡紫
    red|FF0000|Red|红|紅
    rosybrown|BC8F8F|Rosy Brown||
    royalblue|4169E1|Royal Blue|品蓝|品藍
    saddlebrown|8B4513|Saddle Brown|鞍褐|鞍褐
    salmon|FA8072|Salmon|鲑红|鮭紅
    sandybrown|F4A460|Sandy Brown||
    seagreen|2E8B57|Sea Green|海绿|海綠
    seashell|FFF5EE|Seashell||
    sienna|A0522D|Sienna|赭石|赭石
    silver|C0C0C0|Silver|银|銀
    skyblue|87CEEB|Sky Blue|天空蓝|天空藍
    slateblue|6A5ACD|Slate Blue||
    slategray|708090|Slate Gray||
    snow|FFFAFA|Snow|雪白|雪白
    springgreen|00FF7F|Spring Green|春绿|春綠
    steelblue|4682B4|Steel Blue|钢蓝|鋼藍
    tan|D2B48C|Tan|棕褐|棕褐
    teal|008080|Teal|蓝绿|藍綠
    thistle|D8BFD8|Thistle||
    tomato|FF6347|Tomato|番茄红|番茄紅
    turquoise|40E0D0|Turquoise|绿松石|綠松石
    violet|EE82EE|Violet|紫罗兰|紫羅蘭
    wheat|F5DEB3|Wheat|小麦色|小麥色
    white|FFFFFF|White|白|白
    whitesmoke|F5F5F5|White Smoke|烟白|煙白
    yellow|FFFF00|Yellow|黄|黃
    yellowgreen|9ACD32|Yellow Green|黄绿|黃綠
    """

    private static let aliases: [String: String] = [
        "grey": "gray",
        "darkgrey": "darkgray",
        "dimgrey": "dimgray",
        "lightgrey": "lightgray",
        "lightslategrey": "lightslategray",
        "slategrey": "slategray",
        "darkslategrey": "darkslategray",
        "aqua": "cyan",
        "fuchsia": "magenta",
        "红色": "red",
        "紅色": "red",
        "绿色": "green",
        "綠色": "green",
        "蓝色": "blue",
        "藍色": "blue",
        "白色": "white",
        "黑色": "black",
        "黄色": "yellow",
        "黃色": "yellow",
        "紫色": "purple",
        "粉色": "pink",
        "橙色": "orange",
        "棕色": "brown",
        "灰色": "gray",
        "青色": "cyan",
    ]

    private static let indexed: [Entry] = table
        .split(separator: "\n")
        .compactMap(parseEntry)

    private static let byID: [String: Entry] = Dictionary(uniqueKeysWithValues: indexed.map { ($0.id, $0) })

    private static let byName: [String: ColorSample] = {
        var names: [String: ColorSample] = [:]
        for entry in indexed {
            for name in [entry.englishName, entry.zhHans, entry.zhHant] where !name.isEmpty {
                let key = normalize(name)
                if names[key] == nil {
                    names[key] = entry.sample
                }
            }
        }
        return names
    }()

    private static func parseEntry(_ line: Substring) -> Entry? {
        let fields = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5,
              let sample = ColorTextCodec.parse("#\(fields[1])") else { return nil }
        let color = sample.quantized()
        return Entry(
            id: fields[0],
            sample: color,
            englishName: fields[2],
            zhHans: fields[3],
            zhHant: fields[4],
            lab: ColorMetrics.lab(red: color.red, green: color.green, blue: color.blue)
        )
    }
}
