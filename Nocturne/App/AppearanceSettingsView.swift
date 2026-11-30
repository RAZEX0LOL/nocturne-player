import SwiftUI
import UIKit

struct AppearanceSettingsView: View {
    @Bindable private var appearance = Appearance.shared
    @Environment(PlayerStore.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var moreAccents = false
    @State private var iconName = UIApplication.shared.alternateIconName
    @State private var iconError: String?

    private static let icons: [(name: String?, title: String, preview: String)] = [
        (nil, String(localized: "Ночь"), "IconPreview-Default"), ("AppIcon-Dawn", String(localized: "Рассвет"), "IconPreview-Dawn"),
        ("AppIcon-Mint", String(localized: "Мята"), "IconPreview-Mint"), ("AppIcon-Mono", String(localized: "Моно"), "IconPreview-Mono"),
        ("AppIcon-Light", String(localized: "Светлая"), "IconPreview-Light")
    ]
    private static let accents: [Appearance.AccentChoice] = [.indigo, .cobalt, .iris, .lagoon, .glacier, .orchid, .raspberry, .cover, .custom]
    private static let classicAccents = Appearance.AccentChoice.allCases.filter { !accents.contains($0) }

    private enum Part: String, CaseIterable {
        case palette = "Палитра интерфейса", accent = "Акцентный цвет", style = "Мой стиль", player = "Плеер"
        case shape = "Форма", library = "Медиатека", icon = "Иконка приложения"
        var title: String { String(localized: String.LocalizationValue(rawValue)) }
    }

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width >= 550 && !typeSize.isAccessibilitySize
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        VStack(alignment: .leading, spacing: 16) {
                            if wide {
                                HStack(alignment: .top, spacing: 18) {
                                    preview(wide: true).frame(width: min(230, bounds.size.width * 0.32))
                                    paletteSettings
                                }
                            } else {
                                preview(wide: false)
                                paletteSettings
                            }
                        }.id(Part.palette)
                        accentSettings
                        personalStyle
                        studioSection(.player) { playerSettings }
                        studioSection(.shape) {
                            Picker(String(localized: "Углы"), selection: $appearance.corners) {
                                ForEach(Appearance.Corners.allCases) { Text($0.title).tag($0) }
                            }
                            .accessibilityIdentifier("appearance.corners")
                            Divider()
                            Toggle(String(localized: "Скруглённый шрифт"), isOn: $appearance.roundedFont)
                        }
                        studioSection(.library) {
                            Toggle(String(localized: "Альбомы сеткой"), isOn: $appearance.libraryGrid)
                            Divider()
                            NavigationLink { HomeSectionsView() } label: {
                                Label(String(localized: "Разделы главной"), systemImage: "square.grid.2x2")
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }.accessibilityIdentifier("appearance.home-sections")
                        }
                        if UIApplication.shared.supportsAlternateIcons { appIcons }
                    }
                    .padding(.horizontal, wide ? 24 : 18).padding(.vertical, 16)
                    .frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(Part.allCases.filter { $0 != .icon || UIApplication.shared.supportsAlternateIcons }, id: \.self) { part in
                                Button(part.title) {
                                    proxy.scrollTo(part, anchor: .top)
                                }
                            }
                        } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel(String(localized: "Разделы оформления")).accessibilityIdentifier("appearance.sections")
                    }
                }
            }
        }
        .background(Theme.background).foregroundStyle(Theme.primary)
        .navigationTitle(String(localized: "Оформление")).navigationBarTitleDisplayMode(.inline)
        .onAppear { if Self.classicAccents.contains(appearance.accent) { moreAccents = true } }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil).tracking(-0.7)
            .foregroundStyle(Theme.primary).accessibilityAddTraits(.isHeader)
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(10)))
            .overlay { RoundedRectangle(cornerRadius: Theme.radius(10)).strokeBorder(Theme.divider, lineWidth: 1).allowsHitTesting(false) }
    }

    private func studioSection<Content: View>(_ part: Part, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(part.title)
            panel(content: content)
        }.id(part)
    }

    private func preview(wide: Bool) -> some View {
        let demo = DemoLibrary.albums.first
        let song = player.current
        let title = song?.title ?? demo?.name ?? String(localized: "Предпросмотр")
        let artist = song?.artist ?? demo?.artist ?? ""
        let artwork = wide ? 112.0 : 62.0
        let layout = wide || typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                        : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return VStack(alignment: .leading, spacing: 11) {
            Text(String(localized: "Предпросмотр")).font(Theme.listeningMono(.footnote)).fontDesign(nil).foregroundStyle(Theme.secondary)
            layout {
                Group {
                    if let song { Cover(id: song.coverArt, size: artwork) }
                    else { Image("ListeningCover0").resizable().scaledToFill().frame(width: artwork, height: artwork).clipped() }
                }.clipShape(RoundedRectangle(cornerRadius: Theme.radius(8))).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil)
                    if !artist.isEmpty { Text(artist).font(.footnote).foregroundStyle(Theme.secondary) }
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "play.fill").font(.footnote).foregroundStyle(Theme.onAccent)
                    .frame(width: 28, height: 28).background(Theme.accent, in: Circle())
                GeometryReader { geometry in
                    Capsule().fill(Theme.raised)
                        .overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: geometry.size.width * 0.42) }
                }.frame(height: 4)
            }.accessibilityHidden(true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(12)))
        .overlay { RoundedRectangle(cornerRadius: Theme.radius(12)).strokeBorder(Theme.divider, lineWidth: 1) }
        .accessibilityElement(children: .combine).accessibilityIdentifier("appearance.preview")
    }

    private var paletteSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                heading(String(localized: "Тема"))
                Spacer(minLength: 4)
                Picker(String(localized: "Тема"), selection: $appearance.theme) {
                    ForEach([Appearance.ThemeMode.system, .light, .dark, .oled]) { Text($0.title).tag($0) }
                }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("appearance.theme")
            }
            heading(Part.palette.title)
            LazyVGrid(columns: columns(minimum: 130), alignment: .leading, spacing: 8) {
                ForEach(Appearance.SurfacePalette.allCases) { option in
                    let colors = option.tones(dark: colorScheme == .dark)
                    choiceButton(title: option.title, selected: option == appearance.palette,
                                 id: "appearance.palette." + option.rawValue, action: { appearance.palette = option }) {
                        HStack(spacing: 0) {
                            ForEach([colors.background, colors.surface, colors.raised], id: \.self) { hex in
                                Color(uiColor: Theme.rgb(hex)).frame(width: 7)
                            }
                        }
                        .frame(width: 21, height: 23)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.secondary.opacity(0.65)) }
                    }
                }
            }
            Toggle(String(localized: "Повышенный контраст"), isOn: $appearance.highContrast)
                .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("appearance.contrast")
        }
    }

    private var accentSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(Part.accent.title)
            accentGrid(Self.accents)
            if appearance.accent == .custom {
                panel {
                    let hex = String(format: "#%06X", appearance.customAccent.raw)
                    ColorPicker(selection: Binding(
                        get: { Color(uiColor: Theme.rgb(appearance.customAccent.raw)) },
                        set: { if let raw = Theme.rgbValue($0) { appearance.customAccent = appearance.palette.customColor(raw) } }
                    ), supportsOpacity: false) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(localized: "Свой цвет"))
                            Text(verbatim: hex).font(Theme.listeningMono(.footnote)).fontDesign(nil).foregroundStyle(Theme.secondary)
                        }
                    }
                    .accessibilityLabel(String(localized: "Свой цвет")).accessibilityValue(hex)
                    .accessibilityIdentifier("appearance.custom.picker")
                }
            } else if appearance.accent == .cover {
                Text(String(localized: "«Из обложки» подбирает цвет под текущий трек."))
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            DisclosureGroup(isExpanded: $moreAccents) {
                accentGrid(Self.classicAccents).padding(.top, 8)
            } label: {
                Text(String(localized: "Другие цвета")).font(.subheadline).foregroundStyle(Theme.primary).frame(minHeight: 44)
            }.accessibilityIdentifier("appearance.more-accents")
        }.id(Part.accent)
    }

    private func columns(minimum: CGFloat) -> [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: minimum), spacing: 8)]
    }

    private func accentGrid(_ items: [Appearance.AccentChoice]) -> some View {
        LazyVGrid(columns: columns(minimum: 130), alignment: .leading, spacing: 8) {
            ForEach(items) { choice in
                choiceButton(title: choice.title, selected: choice == appearance.accent,
                             id: "appearance.accent." + choice.rawValue, action: { appearance.accent = choice }) {
                    Circle().fill(Theme.color(for: choice)).frame(width: 22, height: 22)
                        .overlay {
                            if choice == .cover { Image(systemName: "photo").font(.caption).foregroundStyle(Theme.onAccent) }
                            if choice == .custom { Image(systemName: "paintbrush.pointed").font(.caption).foregroundStyle(Theme.onAccent) }
                        }
                }
            }
        }
    }

    private func choiceButton<Content: View>(title: String, selected: Bool, id: String, action: @escaping () -> Void,
                                             @ViewBuilder sample: () -> Content) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                sample().accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(Theme.accent) }
            }
            .padding(.vertical, 6).padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(8)))
            .overlay { RoundedRectangle(cornerRadius: Theme.radius(8)).strokeBorder(selected ? Theme.accent : Theme.divider, lineWidth: selected ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var personalStyle: some View {
        studioSection(.style) {
            if let saved = appearance.savedStyle {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: saved == appearance.currentStyle ? "checkmark.circle.fill" : "bookmark")
                        .foregroundStyle(Theme.accent).accessibilityHidden(true)
                    Text([saved.theme.title, saved.palette.title, saved.accent.title].joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("appearance.saved-summary")
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                      : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button { appearance.saveStyle() } label: {
                    Text(String(localized: "Сохранить стиль")).padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius(8))).foregroundStyle(Theme.onAccent)
                }.accessibilityIdentifier("appearance.save")
                let canApply = appearance.savedStyle != nil && appearance.savedStyle != appearance.currentStyle
                Button {
                    appearance.applySavedStyle()
                    if Self.classicAccents.contains(appearance.accent) { moreAccents = true }
                } label: {
                    Text(String(localized: "Применить стиль")).padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius(8)))
                        .foregroundStyle(canApply ? Theme.primary : Theme.secondary)
                }.disabled(!canApply).accessibilityIdentifier("appearance.apply")
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var playerSettings: some View {
        Picker(String(localized: "Фон"), selection: $appearance.playerBackground) {
            ForEach(Appearance.PlayerBackground.allCases) { Text($0.title).tag($0) }
        }
        Divider()
        Toggle(String(localized: "Уменьшать обложку на паузе"), isOn: $appearance.animateCover)
        Toggle(String(localized: "Свайп по обложке — смена трека"), isOn: $appearance.coverSwipe)
        #if !targetEnvironment(macCatalyst)
        Toggle(String(localized: "Виброотклик"), isOn: $appearance.haptics)
        #endif
        Divider()
        Picker(String(localized: "Кнопка мини-плеера"), selection: $appearance.miniButton) {
            ForEach(Appearance.MiniButton.allCases) { Text($0.title).tag($0) }
        }
        Divider()
        HStack {
            Text(String(localized: "Размер текста песен"))
            Spacer()
            Text(appearance.lyricsScale, format: .percent).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        Slider(value: $appearance.lyricsScale, in: 0.8...1.6, step: 0.1)
            .accessibilityLabel(String(localized: "Размер текста песен")).accessibilityValue(appearance.lyricsScale.formatted(.percent))
        Toggle(String(localized: "Текст песни по центру"), isOn: $appearance.lyricsCentered)
    }

    private var appIcons: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(Part.icon.title)
            LazyVGrid(columns: columns(minimum: 130), alignment: .leading, spacing: 8) {
                ForEach(Self.icons, id: \.title) { icon in
                    choiceButton(title: icon.title, selected: iconName == icon.name, id: "appearance.icon." + (icon.name ?? "default"),
                                 action: { setIcon(icon.name) }) {
                        Image(icon.preview).resizable().frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            if let iconError { Text(iconError).font(.footnote).foregroundStyle(Theme.secondary) }
        }.id(Part.icon)
    }

    private func setIcon(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons, name != iconName else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(name)
                iconName = name
                iconError = nil
            } catch { iconError = error.localizedDescription }
        }
    }
}

struct HomeSectionsView: View {
    @Bindable private var appearance = Appearance.shared
    var body: some View {
        List {
            Section {
                ForEach(appearance.homeOrder) { section in
                    Toggle(section.title, isOn: Binding(
                        get: { !appearance.hiddenHome.contains(section) },
                        set: { visible in
                            if visible { appearance.hiddenHome.remove(section) } else { appearance.hiddenHome.insert(section) }
                        }))
                    .frame(minHeight: 44).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                    .accessibilityIdentifier("appearance.home." + section.rawValue)
                }.onMove { appearance.homeOrder.move(fromOffsets: $0, toOffset: $1) }
            } footer: { Text(String(localized: "Перетащи, чтобы изменить порядок; выключи, чтобы скрыть раздел.")) }
            .listRowBackground(Theme.surface)
            Button { appearance.resetHome() } label: {
                Label(String(localized: "Вернуть по умолчанию"), systemImage: "arrow.counterclockwise")
            }.listRowBackground(Theme.surface)
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle(String(localized: "Разделы главной")).navigationBarTitleDisplayMode(.inline)
    }
}
