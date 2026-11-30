import SwiftUI
import UIKit
import CoreText

/// User-facing look & feel settings. Views read them through `Theme`, so Observation re-renders
/// everything that depends on a colour when a setting (or the current cover) changes.
@MainActor @Observable
final class Appearance {
    static let shared = Appearance()

    enum ThemeMode: String, CaseIterable, Identifiable {
        case dark, oled, light, system
        var id: String { rawValue }
        var title: String {
            switch self {
            case .dark: String(localized: "Тёмная")
            case .oled: String(localized: "Чёрная (OLED)")
            case .light: String(localized: "Светлая")
            case .system: String(localized: "Как в системе")
            }
        }
    }

    enum AccentChoice: String, CaseIterable, Identifiable {
        case indigo, cobalt, iris, custom, cover, lavender, mint, coral, amber, sky, rose, lime
        var id: String { rawValue }
        var title: String {
            switch self {
            case .indigo: String(localized: "Индиго")
            case .cobalt: String(localized: "Кобальт")
            case .iris: String(localized: "Ирис")
            case .custom: String(localized: "Свой цвет")
            case .cover: String(localized: "Из обложки")
            case .lavender: String(localized: "Лаванда")
            case .mint: String(localized: "Мята")
            case .coral: String(localized: "Коралл")
            case .amber: String(localized: "Янтарь")
            case .sky: String(localized: "Небо")
            case .rose: String(localized: "Роза")
            case .lime: String(localized: "Лайм")
            }
        }

    }

    enum PlayerBackground: String, CaseIterable, Identifiable {
        case artwork, blur, gradient, solid
        var id: String { rawValue }
        var title: String {
            switch self {
            case .artwork: String(localized: "Обложка")
            case .blur: String(localized: "Размытая обложка")
            case .gradient: String(localized: "Градиент")
            case .solid: String(localized: "Однотонный")
            }
        }
    }

    enum MiniButton: String, CaseIterable, Identifiable {
        case next, forward15
        var id: String { rawValue }
        var title: String { self == .next ? String(localized: "Следующий трек") : String(localized: "Вперёд на 15 с") }
    }

    /// Corners of cards, covers and buttons: a multiplier for every radius in the app.
    enum Corners: String, CaseIterable, Identifiable {
        case sharp, normal, round
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sharp: String(localized: "Острые")
            case .normal: String(localized: "Обычные")
            case .round: String(localized: "Круглые")
            }
        }
        var scale: CGFloat {
            switch self {
            case .sharp: 0.3
            case .normal: 1
            case .round: 1.6
            }
        }
    }

    enum HomeSection: String, CaseIterable, Identifiable, Codable {
        case recentlyPlayed, recentlyAdded, starredSongs, frequent, favoriteAlbums, discover
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recentlyPlayed: String(localized: "Недавно слушал")
            case .recentlyAdded: String(localized: "Недавно добавлено")
            case .starredSongs: String(localized: "Любимые треки")
            case .frequent: String(localized: "Часто слушаю")
            case .favoriteAlbums: String(localized: "Любимые альбомы")
            case .discover: String(localized: "Случайные альбомы")
            }
        }
    }

    var theme: ThemeMode { didSet { store(theme.rawValue, "theme") } }
    var accent: AccentChoice { didSet { store(accent.rawValue, "accent") } }
    var customAccent: CustomAccent { didSet { store(String(format: "%06X", customAccent.raw), "customAccent") } }
    var playerBackground: PlayerBackground { didSet { store(playerBackground.rawValue, "playerBackground") } }
    var miniButton: MiniButton { didSet { store(miniButton.rawValue, "miniButton") } }
    var libraryGrid: Bool { didSet { store(libraryGrid, "libraryGrid") } }
    var lyricsScale: Double { didSet { store(lyricsScale, "lyricsScale") } }
    var lyricsCentered: Bool { didSet { store(lyricsCentered, "lyricsCentered") } }
    var corners: Corners { didSet { store(corners.rawValue, "corners") } }
    /// SF Rounded across the whole app.
    var roundedFont: Bool { didSet { store(roundedFont, "roundedFont") } }
    var haptics: Bool { didSet { store(haptics, "haptics") } }
    var animateCover: Bool { didSet { store(animateCover, "animateCover") } }
    var coverSwipe: Bool { didSet { store(coverSwipe, "coverSwipe") } }
    var homeOrder: [HomeSection] { didSet { store(homeOrder.map(\.rawValue), "homeOrder") } }
    var hiddenHome: Set<HomeSection> { didSet { store(hiddenHome.map(\.rawValue), "hiddenHome") } }
    /// Dominant vivid colour of the current cover; drives the "from cover" accent and the gradient background.
    var coverColor: UIColor?

    var colorScheme: ColorScheme? {
        switch theme {
        case .light: .light
        case .system: nil
        case .dark, .oled: .dark
        }
    }

    var visibleHome: [HomeSection] { homeOrder.filter { !hiddenHome.contains($0) } }

    private init() {
        let defaults = UserDefaults.standard
        theme = Self.stored("theme", ThemeMode.dark)
        accent = Self.stored("accent", AccentChoice.indigo)
        let raw = defaults.string(forKey: "appearance.customAccent").flatMap { UInt32($0, radix: 16) } ?? 0x9698FF
        customAccent = CustomAccent(raw & 0xFFFFFF)
        playerBackground = Self.stored("playerBackground", PlayerBackground.artwork)
        miniButton = Self.stored("miniButton", MiniButton.next)
        libraryGrid = defaults.object(forKey: "appearance.libraryGrid") as? Bool ?? true
        lyricsScale = defaults.object(forKey: "appearance.lyricsScale") as? Double ?? 1
        lyricsCentered = defaults.bool(forKey: "appearance.lyricsCentered")
        corners = Self.stored("corners", Corners.normal)
        roundedFont = defaults.bool(forKey: "appearance.roundedFont")
        haptics = defaults.object(forKey: "appearance.haptics") as? Bool ?? true
        animateCover = defaults.object(forKey: "appearance.animateCover") as? Bool ?? true
        coverSwipe = defaults.object(forKey: "appearance.coverSwipe") as? Bool ?? true
        let saved = (defaults.stringArray(forKey: "appearance.homeOrder") ?? []).compactMap(HomeSection.init)
        // Sections added in later versions go to the end of a saved order.
        homeOrder = saved + HomeSection.allCases.filter { !saved.contains($0) }
        hiddenHome = Set((defaults.stringArray(forKey: "appearance.hiddenHome") ?? []).compactMap(HomeSection.init))
    }

    private nonisolated static func stored<T: RawRepresentable & Sendable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        guard let raw = UserDefaults.standard.string(forKey: "appearance." + key), let value = T(rawValue: raw) else { return fallback }
        return value
    }

    func resetHome() { homeOrder = HomeSection.allCases; hiddenHome = [] }

    private func store(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: "appearance." + key) }
}

@MainActor
enum Theme {
    private static var appearance: Appearance { Appearance.shared }
    private static var isOLED: Bool { appearance.theme == .oled }

    private static let listeningFonts: Void = {
        // Шрифты встроены в Assets.car, у начертаний нет отдельных файловых URL.
        for name in ["JetBrainsMono-Regular", "JetBrainsMono-SemiBold"] {
            guard let data = NSDataAsset(name: name)?.data,
                  let provider = CGDataProvider(data: data as CFData),
                  let font = CGFont(provider) else { continue }
            CTFontManagerRegisterGraphicsFont(font, nil)
        }
    }()

    static func listeningMono(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        _ = listeningFonts
        let face = weight == .bold || weight == .semibold ? "JetBrainsMono-SemiBold" : "JetBrainsMono-Regular"
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
        return .custom(face, size: size, relativeTo: style)
    }

    static func listeningDisplay(_ size: CGFloat) -> Font {
        _ = listeningFonts
        return .custom("JetBrainsMono-SemiBold", size: size, relativeTo: .largeTitle)
    }

    /// A corner radius scaled by the "Corners" setting.
    static func radius(_ value: CGFloat) -> CGFloat { value * appearance.corners.scale }

    static var background: Color { isOLED ? .black : palette(0x0D1016, 0xF8F9FD) }
    static var surface: Color { isOLED ? palette(0x171717, 0xEEF0F7) : palette(0x151A23, 0xEEF0F7) }
    static let raised = palette(0x222A37, 0xE2E5F0)
    static let divider = palette(0x2E3848, 0xD2D6E4)
    static let primary = palette(0xF4F5FA, 0x202231)
    static let secondary = palette(0xB6BFCD, 0x555D72)
    static var onAccent: Color {
        if appearance.accent == .custom {
            return palette(appearance.customAccent.dark.foreground, appearance.customAccent.light.foreground)
        }
        return palette(0x111329, 0xFFFFFF)
    }
    static var accent: Color { color(for: appearance.accent) }

    static func color(for choice: Appearance.AccentChoice) -> Color {
        switch choice {
        case .indigo: return palette(0xA6ADFF, 0x514BCA)
        case .cobalt: return palette(0x7EACFF, 0x2855B6)
        case .iris: return palette(0xB59AFF, 0x6D3FB2)
        case .custom:
            return palette(appearance.customAccent.dark.fill, appearance.customAccent.light.fill)
        case .cover: return adapted(appearance.coverColor ?? UIColor(hue: 0.72, saturation: 0.34, brightness: 1, alpha: 1))
        case .lavender: return preset(0.72, 0.34)
        case .mint: return preset(0.44, 0.45)
        case .coral: return preset(0.03, 0.52)
        case .amber: return preset(0.11, 0.62)
        case .sky: return preset(0.57, 0.48)
        case .rose: return preset(0.93, 0.42)
        case .lime: return preset(0.22, 0.55)
        }
    }

    static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    static func rgbValue(_ color: Color) -> UInt32? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let channels = UIColor(color).cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              channels.count >= 3 else { return nil }
        func byte(_ i: Int) -> UInt32 { UInt32((min(1, max(0, channels[i])) * 255).rounded()) }
        return byte(0) << 16 | byte(1) << 8 | byte(2)
    }

    private static func preset(_ hue: CGFloat, _ saturation: CGFloat) -> Color {
        adapted(UIColor(hue: hue, saturation: saturation, brightness: 1, alpha: 1))
    }

    private static func palette(_ dark: UInt32, _ light: UInt32) -> Color {
        dynamic(dark: rgb(dark), light: rgb(light))
    }

    /// Light pastel on dark backgrounds, deeper tone on light ones, so contrast stays readable either way.
    private static func adapted(_ color: UIColor) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return dynamic(dark: UIColor(hue: hue, saturation: min(saturation, 0.5), brightness: 0.98, alpha: 1),
                       light: UIColor(hue: hue, saturation: max(min(saturation + 0.25, 0.85), 0.45), brightness: 0.45, alpha: 1))
    }

    /// Built outside the main actor on purpose: SwiftUI resolves dynamic colours on its background
    /// render thread, and a main-actor closure there traps Swift's isolation check (crash on device).
    private nonisolated static func dynamic(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }
}

enum CoverPalette {
    /// Picks the most prominent vivid hue of an image (24×24 sample, hue buckets weighted by saturation × brightness).
    nonisolated static func vibrantColor(of image: UIImage) -> UIColor? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var buckets = [(weight: CGFloat, hue: CGFloat, saturation: CGFloat)](repeating: (0, 0, 0), count: 12)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let color = UIColor(red: CGFloat(pixels[index]) / 255, green: CGFloat(pixels[index + 1]) / 255,
                                blue: CGFloat(pixels[index + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            guard saturation > 0.15, brightness > 0.2 else { continue }
            let weight = saturation * brightness
            let slot = min(Int(hue * 12), 11)
            buckets[slot].weight += weight
            buckets[slot].hue += hue * weight
            buckets[slot].saturation += saturation * weight
        }
        guard let best = buckets.max(by: { $0.weight < $1.weight }), best.weight > 0.5 else { return nil }
        return UIColor(hue: best.hue / best.weight, saturation: best.saturation / best.weight, brightness: 1, alpha: 1)
    }
}
