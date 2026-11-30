import SwiftUI
import UIKit
import CoreText

/// User-facing look & feel settings. Views read them through `Theme`, so Observation re-renders
/// everything that depends on a colour when a setting (or the current cover) changes.
@MainActor @Observable
final class Appearance {
    static let shared = Appearance()

    enum ThemeMode: String, CaseIterable, Identifiable, Codable {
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

    enum AccentChoice: String, CaseIterable, Identifiable, Codable {
        case indigo, cobalt, iris, lagoon, glacier, orchid, raspberry, custom, cover, lavender, mint, coral, amber, sky, rose, lime
        var id: String { rawValue }
        var title: String {
            switch self {
            case .indigo: String(localized: "Индиго")
            case .cobalt: String(localized: "Кобальт")
            case .iris: String(localized: "Ирис")
            case .lagoon: String(localized: "Лагуна")
            case .glacier: String(localized: "Ледник")
            case .orchid: String(localized: "Орхидея")
            case .raspberry: String(localized: "Малина")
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

    enum SurfacePalette: String, CaseIterable, Identifiable, Codable {
        case original, midnight, grove, plum
        var id: String { rawValue }
        var title: String {
            switch self {
            case .original: String(localized: "Исходная")
            case .midnight: String(localized: "Полночь")
            case .grove: String(localized: "Хвоя")
            case .plum: String(localized: "Слива")
            }
        }

        struct Tones {
            var background, surface, raised, divider: UInt32
        }

        func tones(dark: Bool) -> Tones {
            switch (self, dark) {
            case (.original, true): Tones(background: 0x0D1016, surface: 0x151A23, raised: 0x222A37, divider: 0x2E3848)
            case (.original, false): Tones(background: 0xF8F9FD, surface: 0xEEF0F7, raised: 0xE2E5F0, divider: 0xD2D6E4)
            case (.midnight, true): Tones(background: 0x0B1122, surface: 0x151E35, raised: 0x202C48, divider: 0x344563)
            case (.midnight, false): Tones(background: 0xF3F6FF, surface: 0xE8EDFA, raised: 0xDAE2F5, divider: 0xBBC7E1)
            case (.grove, true): Tones(background: 0x0D1915, surface: 0x15251E, raised: 0x21362B, divider: 0x354C40)
            case (.grove, false): Tones(background: 0xF2F7F1, surface: 0xE6EFE5, raised: 0xD6E4D6, divider: 0xB9CDBD)
            case (.plum, true): Tones(background: 0x19121C, surface: 0x251B2A, raised: 0x35273B, divider: 0x4D3956)
            case (.plum, false): Tones(background: 0xFAF4FA, surface: 0xF2E8F2, raised: 0xE7D9E8, divider: 0xCEBBD0)
            }
        }

        func customColor(_ raw: UInt32) -> CustomAccent {
            if self == .original { return CustomAccent(raw) }
            let dark = tones(dark: true), light = tones(dark: false)
            return CustomAccent(raw, darkSurfaces: [dark.background, dark.surface, dark.raised],
                                lightSurfaces: [light.background, light.surface, light.raised])
        }
    }

    struct SavedStyle: Codable, Equatable {
        let theme: ThemeMode
        let palette: SurfacePalette
        let accent: AccentChoice
        let customRGB: UInt32
        let corners: Corners
        let highContrast: Bool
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
    enum Corners: String, CaseIterable, Identifiable, Codable {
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
    var palette: SurfacePalette {
        didSet {
            store(palette.rawValue, "palette")
            let adjusted = palette.customColor(customAccent.raw)
            if adjusted != customAccent { customAccent = adjusted }
        }
    }
    var highContrast: Bool { didSet { store(highContrast, "highContrast") } }
    private(set) var savedStyle: SavedStyle?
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

    private static let preferences: UserDefaults = {
        #if DEBUG
        // UI-тест на реальном Mac сохраняет и вновь открывает стиль, не перезаписывая стиль владельца.
        if let identifier = ProcessInfo.processInfo.environment["NOCTURNE_TEST_STYLE"].flatMap(UUID.init(uuidString:)),
           let isolated = UserDefaults(suiteName: "app.nocturne.music.tests.style." + identifier.uuidString) {
            return isolated
        }
        #endif
        return .standard
    }()

    private init() {
        let defaults = Self.preferences
        theme = Self.stored("theme", ThemeMode.dark)
        accent = Self.stored("accent", AccentChoice.indigo)
        let raw = defaults.string(forKey: "appearance.customAccent").flatMap { UInt32($0, radix: 16) } ?? 0x9698FF
        let selectedPalette = Self.stored("palette", SurfacePalette.original)
        palette = selectedPalette
        highContrast = defaults.bool(forKey: "appearance.highContrast")
        savedStyle = defaults.data(forKey: "appearance.savedStyle").flatMap { try? JSONDecoder().decode(SavedStyle.self, from: $0) }
        customAccent = selectedPalette.customColor(raw & 0xFFFFFF)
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

    private static func stored<T: RawRepresentable & Sendable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        guard let raw = preferences.string(forKey: "appearance." + key), let value = T(rawValue: raw) else { return fallback }
        return value
    }

    var currentStyle: SavedStyle {
        SavedStyle(theme: theme, palette: palette, accent: accent, customRGB: customAccent.raw, corners: corners, highContrast: highContrast)
    }

    func saveStyle() {
        let style = currentStyle
        guard let data = try? JSONEncoder().encode(style) else { return }
        store(data, "savedStyle")
        savedStyle = style
    }

    func applySavedStyle() {
        guard let savedStyle else { return }
        palette = savedStyle.palette
        customAccent = palette.customColor(savedStyle.customRGB & 0xFFFFFF)
        accent = savedStyle.accent
        corners = savedStyle.corners
        highContrast = savedStyle.highContrast
        theme = savedStyle.theme
    }

    func resetHome() { homeOrder = HomeSection.allCases; hiddenHome = [] }

    private func store(_ value: Any, _ key: String) { Self.preferences.set(value, forKey: "appearance." + key) }
}

struct PresentedAppearance: ViewModifier {
    @Bindable private var appearance = Appearance.shared
    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.colorScheme)
    }
}

/// Открытая нативная модалка сохраняет traits своего UIWindow; переключение темы должно менять и его.
struct AppearanceWindowStyle: UIViewRepresentable {
    let mode: Appearance.ThemeMode

    final class WindowProbe: UIView {
        var mode: UIUserInterfaceStyle = .unspecified
        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyMode()
        }
        func applyMode() {
            guard let window, window.overrideUserInterfaceStyle != mode else { return }
            window.overrideUserInterfaceStyle = mode
        }
    }

    func makeUIView(context: Context) -> WindowProbe {
        let view = WindowProbe(frame: .zero)
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: WindowProbe, context: Context) {
        view.mode = switch mode {
        case .system: .unspecified
        case .light: .light
        case .dark, .oled: .dark
        }
        view.applyMode()
    }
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

    static var background: Color { isOLED ? .black : surfaceColor(\.background) }
    static var surface: Color { isOLED && appearance.palette == .original ? palette(0x171717, 0xEEF0F7) : surfaceColor(\.surface) }
    static var raised: Color { surfaceColor(\.raised) }
    static var divider: Color {
        let palette = appearance.palette
        return contrasted(dark: palette.tones(dark: true).divider, light: palette.tones(dark: false).divider,
                          highDark: 0x8190A6, highLight: 0x697388)
    }
    static let primary = palette(0xF4F5FA, 0x202231)
    static var secondary: Color { contrasted(dark: 0xB6BFCD, light: 0x555D72, highDark: 0xE1E7F2, highLight: 0x383D50) }

    private static func surfaceColor(_ key: KeyPath<Appearance.SurfacePalette.Tones, UInt32>) -> Color {
        let selected = appearance.palette
        return palette(selected.tones(dark: true)[keyPath: key], selected.tones(dark: false)[keyPath: key])
    }

    private static func contrasted(dark: UInt32, light: UInt32, highDark: UInt32, highLight: UInt32) -> Color {
        let chosen = appearance.highContrast
        return contrastColor(dark: rgb(dark), light: rgb(light), highDark: rgb(highDark), highLight: rgb(highLight), chosen: chosen)
    }

    private nonisolated static func contrastColor(dark: UIColor, light: UIColor, highDark: UIColor, highLight: UIColor, chosen: Bool) -> Color {
        Color(uiColor: UIColor { traits in
            let high = chosen || traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .light ? (high ? highLight : light) : (high ? highDark : dark)
        })
    }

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
        case .lagoon: return palette(0x55D6CF, 0x006A65)
        case .glacier: return palette(0x88CBF0, 0x17648B)
        case .orchid: return palette(0xE5A3ED, 0x893E94)
        case .raspberry: return palette(0xFF92AD, 0x9D3153)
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

    private struct AdaptedTone: Hashable {
        let hue: CGFloat
        let saturation: CGFloat
        let palette: Appearance.SurfacePalette
    }
    private static var adjustedTones: [AdaptedTone: Color] = [:]

    private static func adapted(_ color: UIColor) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let selected = appearance.palette
        let key = AdaptedTone(hue: hue, saturation: saturation, palette: selected)
        if let cached = adjustedTones[key] { return cached }
        let dark = UIColor(hue: hue, saturation: min(saturation, 0.5), brightness: 0.98, alpha: 1)
        let light = UIColor(hue: hue, saturation: max(min(saturation + 0.25, 0.85), 0.45), brightness: 0.45, alpha: 1)
        let d = selected.tones(dark: true), l = selected.tones(dark: false)
        let darkTone = CustomAccent.resolve(rgbValue(Color(uiColor: dark)) ?? 0xA6ADFF,
                                           toward: 0xFFFFFF, surfaces: [d.background, d.surface, d.raised])
        let lightTone = CustomAccent.resolve(rgbValue(Color(uiColor: light)) ?? 0x514BCA,
                                            toward: 0, surfaces: [l.background, l.surface, l.raised])
        let tone = palette(darkTone.fill, lightTone.fill)
        // Частое обновление таймлайна использует тот же тон. Новые обложки не должны растить кэш без конца.
        if adjustedTones.count >= 48 { adjustedTones.removeAll(keepingCapacity: true) }
        adjustedTones[key] = tone
        return tone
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
