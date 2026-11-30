import AppKit
import Foundation
import PhasmCore

@MainActor
struct EditorSyntaxTheme {
    let baseFont: NSFont
    let boldFont: NSFont

    let plainColor: NSColor
    let keywordColor: NSColor
    let stringColor: NSColor
    let commentColor: NSColor
    let numberColor: NSColor
    let typeColor: NSColor
    let functionColor: NSColor
    let propertyColor: NSColor
    let constantColor: NSColor
    let punctuationColor: NSColor

    func style(for kind: EditorSyntaxTokenKind) -> (color: NSColor, isBold: Bool) {
        switch kind {
        case .plain:
            return (plainColor, false)
        case .comment:
            return (commentColor, false)
        case .string:
            return (stringColor, false)
        case .number:
            return (numberColor, false)
        case .keyword:
            return (keywordColor, true)
        case .constant:
            return (constantColor, false)
        case .constantBuiltin:
            return (keywordColor, true)
        case .type:
            return (typeColor, false)
        case .function:
            return (functionColor, false)
        case .property:
            return (propertyColor, false)
        case .punctuation:
            return (punctuationColor, false)
        case .tag:
            return (keywordColor, true)
        case .heading:
            return (keywordColor, true)
        }
    }
}

@MainActor
enum EditorThemeBuilder {
    static func makeTheme(isDark: Bool, palette: PhasmColorPalette? = nil, baseFont: NSFont) -> EditorSyntaxTheme {
        let boldFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)

        let plainColor = palette.flatMap { NSColor.phasmHex($0.foreground) } ?? NSColor.textColor
        let keywordColor = palette.flatMap { NSColor.phasmHex($0.keyword) } ?? (isDark
            ? NSColor(srgbRed: 0.99, green: 0.37, blue: 0.64, alpha: 1)
            : NSColor(srgbRed: 0.61, green: 0.14, blue: 0.58, alpha: 1))
        let stringColor = palette.flatMap { NSColor.phasmHex($0.string) } ?? (isDark
            ? NSColor(srgbRed: 0.99, green: 0.42, blue: 0.36, alpha: 1)
            : NSColor(srgbRed: 0.77, green: 0.10, blue: 0.09, alpha: 1))
        let commentColor = palette.flatMap { NSColor.phasmHex($0.comment) } ?? (isDark
            ? NSColor(srgbRed: 0.49, green: 0.55, blue: 0.62, alpha: 1)
            : NSColor(srgbRed: 0.42, green: 0.47, blue: 0.53, alpha: 1))
        let numberColor = palette.flatMap { NSColor.phasmHex($0.number) } ?? (isDark
            ? NSColor(srgbRed: 0.82, green: 0.75, blue: 0.41, alpha: 1)
            : NSColor(srgbRed: 0.11, green: 0.00, blue: 0.81, alpha: 1))
        let typeColor = palette.flatMap { NSColor.phasmHex($0.type) } ?? (isDark
            ? NSColor(srgbRed: 0.36, green: 0.85, blue: 0.85, alpha: 1)
            : NSColor(srgbRed: 0.11, green: 0.43, blue: 0.49, alpha: 1))
        let functionColor = palette.flatMap { NSColor.phasmHex($0.function) } ?? (isDark
            ? NSColor(srgbRed: 0.40, green: 0.72, blue: 0.96, alpha: 1)
            : NSColor(srgbRed: 0.20, green: 0.40, blue: 0.64, alpha: 1))
        let propertyColor = palette.flatMap { NSColor.phasmHex($0.property) } ?? (isDark
            ? NSColor(srgbRed: 0.63, green: 0.78, blue: 0.98, alpha: 1)
            : NSColor(srgbRed: 0.19, green: 0.35, blue: 0.58, alpha: 1))
        let constantColor = palette.flatMap { NSColor.phasmHex($0.constant) } ?? (isDark
            ? NSColor(srgbRed: 0.68, green: 0.56, blue: 0.96, alpha: 1)
            : NSColor(srgbRed: 0.42, green: 0.22, blue: 0.72, alpha: 1))
        let punctuationColor = palette.flatMap { NSColor.phasmHex($0.punctuation) } ?? (isDark
            ? NSColor(srgbRed: 0.72, green: 0.75, blue: 0.80, alpha: 1)
            : NSColor(srgbRed: 0.32, green: 0.35, blue: 0.40, alpha: 1))

        return EditorSyntaxTheme(
            baseFont: baseFont,
            boldFont: boldFont,
            plainColor: plainColor,
            keywordColor: keywordColor,
            stringColor: stringColor,
            commentColor: commentColor,
            numberColor: numberColor,
            typeColor: typeColor,
            functionColor: functionColor,
            propertyColor: propertyColor,
            constantColor: constantColor,
            punctuationColor: punctuationColor
        )
    }
}
