import AppKit
import SwiftUI

/// 灵动岛界面外观。默认 UI 是纯黑界面；液态玻璃是完整的第二套主题。
enum IslandUIStyle: String, CaseIterable, Identifiable {
    case black
    case liquidGlass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: return "默认 UI"
        case .liquidGlass: return "液态玻璃"
        }
    }

    var isAvailable: Bool { true }
}

/// 中文字体：决定汉字与中文标点的字形。微软雅黑仅在本机已安装时出现。
enum IslandChineseFont: String, CaseIterable, Identifiable {
    case pingFang
    case hiragino
    case songti
    case yuanti
    case kaiti
    case stHeiti
    case heitiSC
    case microsoftYaHei

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pingFang: return "苹方"
        case .hiragino: return "冬青黑体"
        case .songti: return "宋体"
        case .yuanti: return "圆体"
        case .kaiti: return "楷体"
        case .stHeiti: return "华文黑体"
        case .heitiSC: return "黑体-简"
        case .microsoftYaHei: return "微软雅黑"
        }
    }

    var familyNames: [String] {
        switch self {
        case .pingFang: return ["PingFang SC"]
        case .hiragino: return ["Hiragino Sans GB"]
        case .songti: return ["Songti SC", "STSong"]
        case .yuanti: return ["Yuanti SC", "Yuanti TC"]
        case .kaiti: return ["Kaiti SC", "STKaiti", "KaiTi"]
        case .stHeiti: return ["STHeiti", "Heiti SC"]
        case .heitiSC: return ["Heiti SC", "STHeiti"]
        case .microsoftYaHei: return ["Microsoft YaHei", "微软雅黑", "Microsoft YaHei UI"]
        }
    }

    var isOptional: Bool { self == .microsoftYaHei }

    var isAvailable: Bool {
        guard isOptional else { return true }
        return familyNames.contains { !NSFontManager.shared.availableMembers(ofFontFamily: $0).isNilOrEmpty }
    }

    static var available: [IslandChineseFont] {
        allCases.filter(\.isAvailable)
    }
}

/// 西文字体：与中文字体相互独立，拉丁字母、数字和西文标点优先使用这一套。
enum IslandEnglishFont: String, CaseIterable, Identifiable {
    case sfPro
    case newYork
    case avenirNext
    case optima
    case baskerville
    case didot
    case timesNewRoman
    case bodoni72
    case palatino
    case futura
    case gotham

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sfPro: return "SF Pro"
        case .newYork: return "New York"
        case .avenirNext: return "Avenir Next"
        case .optima: return "Optima"
        case .baskerville: return "Baskerville"
        case .didot: return "Didot"
        case .timesNewRoman: return "Times New Roman"
        case .bodoni72: return "Bodoni 72"
        case .palatino: return "Palatino"
        case .futura: return "Futura"
        case .gotham: return "Gotham"
        }
    }

    var familyName: String? {
        switch self {
        case .sfPro, .newYork: return nil
        case .avenirNext: return "Avenir Next"
        case .optima: return "Optima"
        case .baskerville: return "Baskerville"
        case .didot: return "Didot"
        case .timesNewRoman: return "Times New Roman"
        case .bodoni72: return "Bodoni 72"
        case .palatino: return "Palatino"
        case .futura: return "Futura"
        case .gotham: return "Gotham"
        }
    }

    var isOptional: Bool { self == .gotham }

    var isAvailable: Bool {
        switch self {
        case .sfPro, .newYork: return true
        case .gotham: return ["Gotham", "Gotham Book"].contains { !NSFontManager.shared.availableMembers(ofFontFamily: $0).isNilOrEmpty }
        default:
            guard let familyName else { return false }
            return !NSFontManager.shared.availableMembers(ofFontFamily: familyName).isNilOrEmpty
        }
    }

    static var available: [IslandEnglishFont] {
        allCases.filter(\.isAvailable)
    }
}

private extension Optional where Wrapped: Collection {
    var isNilOrEmpty: Bool {
        switch self {
        case .none: return true
        case .some(let value): return value.isEmpty
        }
    }
}

struct IslandAppearanceSnapshot: Equatable {
    var uiStyle: IslandUIStyle = .black
    /// 月白默认；`.mediaArtwork` 是第八张与固定色互斥的色卡。
    var glassTint: IslandGlassTint = .moonWhite
    /// 液态玻璃的雾光与描边是否缓慢流动；默认保持静止。
    var backgroundMotion: Bool = false
    var chineseFont: IslandChineseFont = .pingFang
    var englishFont: IslandEnglishFont = .sfPro
    var fontScale: Double = 1.0
    /// 备忘录板块单独使用的字体，不影响媒体、通知等其他文字。
    var notesChineseFont: IslandChineseFont = .pingFang
    var notesEnglishFont: IslandEnglishFont = .sfPro

    static let standard = IslandAppearanceSnapshot()

    /// 字号滑杆使用 80%–125%，每格 5%。保存时裁到范围内。
    var clamped: IslandAppearanceSnapshot {
        var copy = self
        copy.fontScale = min(1.25, max(0.80, (copy.fontScale * 100).rounded() / 100))
        return copy
    }

    var usesLiquidGlass: Bool { uiStyle == .liquidGlass }
    var followsMediaArtwork: Bool { glassTint == .mediaArtwork }
}

/// 真实灵动岛的持久化外观设置。设置窗里的改动先停留在草稿，点保存才写到这里。
@MainActor
final class IslandAppearanceSettings: ObservableObject {
    static let shared = IslandAppearanceSettings()

    private static let styleKey = "island.appearance.ui"
    private static let glassTintKey = "island.appearance.glassTint"
    /// 旧版独立的随媒体开关。只用于迁移到第八张色卡，保存后删除。
    private static let legacyFollowsMediaArtworkKey = "island.appearance.followMediaArtwork"
    private static let backgroundMotionKey = "island.appearance.backgroundMotion"
    private static let chineseFontKey = "island.appearance.chineseFont"
    private static let englishFontKey = "island.appearance.englishFont"
    private static let scaleKey = "island.appearance.fontScale"
    private static let notesChineseFontKey = "island.appearance.notesChineseFont"
    private static let notesEnglishFontKey = "island.appearance.notesEnglishFont"
    /// 0.5.105 之前只有一个全局字体；读取时迁移到新的中文字体项。
    private static let legacyFontKey = "island.appearance.font"

    @Published private(set) var current: IslandAppearanceSnapshot

    private init() {
        let defaults = UserDefaults.standard
        let style = IslandUIStyle(rawValue: defaults.string(forKey: Self.styleKey) ?? "") ?? .black
        let storedChinese = defaults.string(forKey: Self.chineseFontKey)
            ?? Self.migratedChineseFont(from: defaults.string(forKey: Self.legacyFontKey))
        let chinese = IslandChineseFont(rawValue: storedChinese) ?? .pingFang
        let storedEnglish = defaults.string(forKey: Self.englishFontKey) ?? ""
        let english = IslandEnglishFont(rawValue: storedEnglish) ?? .sfPro
        let storedTint = defaults.string(forKey: Self.glassTintKey) ?? ""
        let followsMedia = defaults.bool(forKey: Self.legacyFollowsMediaArtworkKey)
        let tint = followsMedia
            ? IslandGlassTint.mediaArtwork
            : (IslandGlassTint(rawValue: storedTint) ?? .moonWhite)
        let backgroundMotion = defaults.bool(forKey: Self.backgroundMotionKey)
        let storedScale = defaults.object(forKey: Self.scaleKey) as? Double ?? 1.0
        let notesChinese = IslandChineseFont(
            rawValue: defaults.string(forKey: Self.notesChineseFontKey) ?? ""
        ) ?? .pingFang
        let notesEnglish = IslandEnglishFont(
            rawValue: defaults.string(forKey: Self.notesEnglishFontKey) ?? ""
        ) ?? .sfPro
        current = IslandAppearanceSnapshot(
            uiStyle: style,
            glassTint: tint,
            backgroundMotion: backgroundMotion,
            chineseFont: chinese,
            englishFont: english,
            fontScale: storedScale,
            notesChineseFont: notesChinese,
            notesEnglishFont: notesEnglish
        ).clamped
    }

    private static func migratedChineseFont(from legacyValue: String?) -> String {
        switch legacyValue {
        case "rounded": return IslandChineseFont.yuanti.rawValue
        case "serif": return IslandChineseFont.songti.rawValue
        case "kaiti": return IslandChineseFont.kaiti.rawValue
        default: return IslandChineseFont.pingFang.rawValue
        }
    }

    func save(_ snapshot: IslandAppearanceSnapshot) {
        let clean = snapshot.clamped
        guard clean != current else { return }
        current = clean
        let defaults = UserDefaults.standard
        defaults.set(clean.uiStyle.rawValue, forKey: Self.styleKey)
        defaults.set(clean.glassTint.rawValue, forKey: Self.glassTintKey)
        defaults.removeObject(forKey: Self.legacyFollowsMediaArtworkKey)
        defaults.set(clean.backgroundMotion, forKey: Self.backgroundMotionKey)
        defaults.set(clean.chineseFont.rawValue, forKey: Self.chineseFontKey)
        defaults.set(clean.englishFont.rawValue, forKey: Self.englishFontKey)
        defaults.set(clean.fontScale, forKey: Self.scaleKey)
        defaults.set(clean.notesChineseFont.rawValue, forKey: Self.notesChineseFontKey)
        defaults.set(clean.notesEnglishFont.rawValue, forKey: Self.notesEnglishFontKey)
        DebugLog.line("appearance saved ui=\(clean.uiStyle.rawValue) glass=\(clean.glassTint.rawValue) motion=\(clean.backgroundMotion) zh=\(clean.chineseFont.rawValue) en=\(clean.englishFont.rawValue) notesZh=\(clean.notesChineseFont.rawValue) notesEn=\(clean.notesEnglishFont.rawValue) scale=\(clean.fontScale)")
    }
}
