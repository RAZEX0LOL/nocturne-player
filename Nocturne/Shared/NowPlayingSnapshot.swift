import SwiftUI
import WidgetKit

/// What the widget shows; written by the app into the shared App Group container.
struct NowPlayingSnapshot: Codable, Sendable {
    static let appGroup = "group.app.nocturne.music"
    static let widgetKind = "NowPlaying"

    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool

    /// Resolved once: every lookup is an XPC round trip to the container manager.
    static let coverURL: URL? =
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("widget-cover.jpg")

    static func load() -> NowPlayingSnapshot? {
        UserDefaults(suiteName: appGroup)?.data(forKey: "nowPlaying").flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save() {
        UserDefaults(suiteName: Self.appGroup)?.set(try? JSONEncoder().encode(self), forKey: "nowPlaying")
    }

    static func clear() {
        UserDefaults(suiteName: appGroup)?.removeObject(forKey: "nowPlaying")
        if let coverURL { try? FileManager.default.removeItem(at: coverURL) }
    }
}

/// Виджет работает в отдельном процессе. Передаём оба оттенка, поскольку экран «Домой»
/// и само приложение могут использовать разные темы.
struct WidgetAccentPair: Codable, Equatable, Sendable {
    private static let key = "widgetAccentPair"
    var dark: UInt32
    var light: UInt32

    init(dark: UInt32, light: UInt32) {
        self.dark = dark
        self.light = light
    }

    @MainActor init(color: Color) {
        func rgb(_ scheme: ColorScheme) -> UInt32 {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let resolved = color.resolve(in: environment)
            func byte(_ channel: Float) -> UInt32 { UInt32((max(0, min(channel, 1)) * 255).rounded()) }
            return byte(resolved.red) << 16 | byte(resolved.green) << 8 | byte(resolved.blue)
        }
        self.init(dark: rgb(.dark), light: rgb(.light))
    }

    static func load() -> Self {
        if let data = UserDefaults(suiteName: NowPlayingSnapshot.appGroup)?.data(forKey: key),
           let stored = try? JSONDecoder().decode(Self.self, from: data) { return stored }
        return Self(dark: 0x9698FF, light: 0x514BCA)
    }

    func syncIfNeeded() {
        guard self != Self.load(), let data = try? JSONEncoder().encode(self),
              let defaults = UserDefaults(suiteName: NowPlayingSnapshot.appGroup) else { return }
        defaults.set(data, forKey: Self.key)
        WidgetCenter.shared.reloadTimelines(ofKind: NowPlayingSnapshot.widgetKind)
    }

    func color(in scheme: ColorScheme) -> Color {
        let rgb = scheme == .light ? light : dark
        return Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }
}
