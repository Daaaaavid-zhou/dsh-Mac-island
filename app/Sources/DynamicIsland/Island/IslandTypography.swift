import AppKit
import CoreText
import SwiftUI

private struct IslandAppearanceEnvironmentKey: EnvironmentKey {
    static let defaultValue = IslandAppearanceSnapshot.standard
}

extension EnvironmentValues {
    var islandAppearance: IslandAppearanceSnapshot {
        get { self[IslandAppearanceEnvironmentKey.self] }
        set { self[IslandAppearanceEnvironmentKey.self] = newValue }
    }
}

/// 把灵动岛文本接到全局中英文字体与字号。只替换文字链上的字体，
/// SF Symbols 图标仍用系统字体，避免自定义中文字体缺少符号字形。
private struct IslandFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let monospacedDigit: Bool
    @Environment(\.islandAppearance) private var appearance

    func body(content: Content) -> some View {
        let font = appearance.font(size: size, weight: weight, design: design)
        content.font(monospacedDigit ? font.monospacedDigit() : font)
    }
}

private struct NotesFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    @Environment(\.islandAppearance) private var appearance

    func body(content: Content) -> some View {
        content.font(appearance.notesFont(size: size, weight: weight, design: design))
    }
}

extension View {
    func islandFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        monospacedDigit: Bool = false
    ) -> some View {
        modifier(IslandFontModifier(
            size: size,
            weight: weight,
            design: design,
            monospacedDigit: monospacedDigit
        ))
    }

    /// 仅用于岛内备忘录板块：中英文字体取自独立设置，字号仍跟随全局比例。
    func notesFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(NotesFontModifier(size: size, weight: weight, design: design))
    }
}

extension IslandAppearanceSnapshot {
    /// SwiftUI 与 AppKit 最终解析为同一个 NSFont：英文/数字用英文字体，缺字时按顺序落到中文字体。
    func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        Font(nsFont(size: size, weight: Self.nsWeight(weight)))
    }

    func notesFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        Font(notesNSFont(size: size, weight: Self.nsWeight(weight)))
    }

    /// 备忘录专用的 AppKit 字体：独立的中英文字体，沿用当前字体缩放比例。
    func notesNSFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        var copy = self
        copy.chineseFont = notesChineseFont
        copy.englishFont = notesEnglishFont
        return copy.nsFont(size: size, weight: weight)
    }

    /// 给 AppKit 的 MarqueeText 和大小测量使用，与 SwiftUI 文本保持同一套中英文字体和字号。
    func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let scaled = max(6, size * fontScale)
        let primary = Self.resolveEnglishFont(englishFont, size: scaled, weight: weight)
        let chinese = Self.resolveChineseFont(chineseFont, size: scaled, weight: weight)
        return Self.attachChineseCascade(chinese, to: primary, size: scaled)
    }

    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        if weight == .ultraLight { return .ultraLight }
        if weight == .thin { return .thin }
        if weight == .light { return .light }
        if weight == .medium { return .medium }
        if weight == .semibold { return .semibold }
        if weight == .bold { return .bold }
        if weight == .heavy { return .heavy }
        if weight == .black { return .black }
        return .regular
    }

    private static func managerWeight(_ weight: NSFont.Weight) -> Int {
        if weight >= .black { return 12 }
        if weight >= .heavy { return 10 }
        if weight >= .bold { return 9 }
        if weight >= .semibold { return 8 }
        if weight >= .medium { return 6 }
        if weight >= .regular { return 5 }
        if weight >= .light { return 4 }
        if weight >= .thin { return 3 }
        if weight >= .ultraLight { return 2 }
        return 5
    }

    private static func resolveEnglishFont(_ choice: IslandEnglishFont, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        switch choice {
        case .sfPro:
            return NSFont.systemFont(ofSize: size, weight: weight)
        case .newYork:
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            if let descriptor = system.fontDescriptor.withDesign(.serif),
               let serif = NSFont(descriptor: descriptor, size: size) {
                return serif
            }
            return system
        default:
            guard let family = choice.familyName else {
                return NSFont.systemFont(ofSize: size, weight: weight)
            }
            return fontFromFamily(family, size: size, weight: weight)
        }
    }

    private static func resolveChineseFont(_ choice: IslandChineseFont, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        for family in choice.familyNames {
            if let font = optionalFontFromFamily(family, size: size, weight: weight) {
                return font
            }
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private static func fontFromFamily(_ family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if let font = optionalFontFromFamily(family, size: size, weight: weight) {
            return font
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private static func optionalFontFromFamily(_ family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let manager = NSFontManager.shared
        guard let members = manager.availableMembers(ofFontFamily: family), !members.isEmpty else {
            return NSFont(name: family, size: size)
        }
        if let chosen = manager.font(
            withFamily: family,
            traits: [],
            weight: managerWeight(weight),
            size: size
        ) {
            return chosen
        }
        let preferredBold = weight >= .semibold
        let sorted = members.sorted { lhs, rhs in
            let lhsBold = String(describing: lhs[0]).lowercased().contains("bold") || String(describing: lhs[0]).contains("W6") || String(describing: lhs[0]).contains("Demi")
            let rhsBold = String(describing: rhs[0]).lowercased().contains("bold") || String(describing: rhs[0]).contains("W6") || String(describing: rhs[0]).contains("Demi")
            return preferredBold ? (lhsBold && !rhsBold) : (!lhsBold && rhsBold)
        }
        for member in sorted {
            if let name = member.first as? String, let font = NSFont(name: name, size: size) {
                return font
            }
        }
        return nil
    }

    /// 把选定的中文字体放到 CoreText 级联最前面；英文主字体没有汉字字形时立刻使用它，
    /// 同时保留系统原有级联用于表情等字符。
    private static func attachChineseCascade(_ chinese: NSFont, to primary: NSFont, size: CGFloat) -> NSFont {
        let primaryCT = primary as CTFont
        let chineseName = CTFontCopyPostScriptName(chinese as CTFont)
        let chineseDescriptor = CTFontDescriptorCreateWithNameAndSize(chineseName, size)
        let existing = CTFontCopyAttribute(primaryCT, kCTFontCascadeListAttribute) as? [CTFontDescriptor] ?? []
        let cascade = [chineseDescriptor] + existing
        let override = CTFontDescriptorCreateWithAttributes(
            [kCTFontCascadeListAttribute: cascade] as CFDictionary
        )
        let combined = CTFontCreateCopyWithAttributes(primaryCT, size, nil, override)
        return combined as NSFont
    }
}
