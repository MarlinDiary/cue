import AppKit
import SwiftUI

// The few UIKit names the phone's shared code uses for pictures, colours and type, as their AppKit counterparts,
// so the words, their pages and their pictures are the same code on the Mac.

typealias UIImage = NSImage
typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIFontDescriptor = NSFontDescriptor

extension NSImage {
    /// The picture's pixels, as UIKit's `cgImage` gives them.
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    /// A picture of these pixels, as UIKit's `UIImage(cgImage:)` makes one: the Mac's own asks for a size, and zero
    /// means the pixels' own, as the phone's scale-1 picture has.
    nonisolated convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: .zero)
    }
}

extension Image {
    init(uiImage: NSImage) { self.init(nsImage: uiImage) }
}

extension Color {
    init(uiColor: NSColor) { self.init(nsColor: uiColor) }
}

/// The light or dark appearance a colour is asked for in, as UIKit's trait collection says it.
struct ColorTraits {
    enum Style { case light, dark }
    var userInterfaceStyle: Style
}

extension NSColor {
    /// A colour that follows light and dark, as UIKit's `UIColor { traits in … }` does.
    convenience init(dynamicProvider: @escaping (ColorTraits) -> NSColor) {
        self.init(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dynamicProvider(ColorTraits(userInterfaceStyle: dark ? .dark : .light))
        }
    }

    static var systemBackground: NSColor { .textBackgroundColor }
    /// iOS's grouped background: a light grey behind white, black in the dark.
    static var systemGroupedBackground: NSColor {
        NSColor(dynamicProvider: { traits in
            traits.userInterfaceStyle == .dark ? NSColor(white: 0.11, alpha: 1)
                : NSColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1)
        })
    }
    static var secondarySystemGroupedBackground: NSColor {
        NSColor(dynamicProvider: { traits in
            traits.userInterfaceStyle == .dark ? NSColor(white: 0.17, alpha: 1) : .white
        })
    }
    static var systemFill: NSColor { NSColor.labelColor.withAlphaComponent(0.12) }
    static var label: NSColor { .labelColor }
    static var secondaryLabel: NSColor { .secondaryLabelColor }
}

extension NSFont {
    /// A line's height, as UIKit gives it.
    var lineHeight: CGFloat { ceil(ascender - descender + leading) }
}
