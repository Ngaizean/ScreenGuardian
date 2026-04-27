import Cocoa

// MARK: - Design Tokens (参考 GLM Quota Monitor)

enum Design {
    // Accent - 靛蓝色
    static let accent = NSColor(red: 0.357, green: 0.373, blue: 0.78, alpha: 1.0)
    static let accentHover = NSColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1.0)

    // Semantic
    static let success = NSColor(red: 0.063, green: 0.725, blue: 0.506, alpha: 1.0)
    static let warning = NSColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)
    static let danger = NSColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1.0)

    // Light mode surfaces
    static let bgPrimary = NSColor(white: 1.0, alpha: 1.0)
    static let bgSecondary = NSColor(red: 0.973, green: 0.976, blue: 0.984, alpha: 1.0)
    static let bgTertiary = NSColor(red: 0.945, green: 0.953, blue: 0.961, alpha: 1.0)
    static let border = NSColor(red: 0.886, green: 0.898, blue: 0.918, alpha: 1.0)
    static let textPrimary = NSColor(red: 0.102, green: 0.114, blue: 0.137, alpha: 1.0)
    static let textSecondary = NSColor(red: 0.361, green: 0.388, blue: 0.439, alpha: 1.0)

    // Radius
    static let rSm: CGFloat = 6
    static let rMd: CGFloat = 10
    static let rLg: CGFloat = 14

    // Fonts
    static let fontTitle = NSFont.systemFont(ofSize: 15, weight: .semibold)
    static let fontBody = NSFont.systemFont(ofSize: 13, weight: .regular)
    static let fontCaption = NSFont.systemFont(ofSize: 11, weight: .regular)
    static let fontSection = NSFont.systemFont(ofSize: 12, weight: .semibold)
    static let fontMono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
}
