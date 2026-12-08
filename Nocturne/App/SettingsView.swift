import SwiftUI

struct SettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlaybackSettings.wifiQualityKey) private var wifiQuality = PlaybackSettings.defaultWifi
    @AppStorage(PlaybackSettings.cellularQualityKey) private var cellularQuality = PlaybackSettings.defaultCellular
    @AppStorage(DownloadStore.qualityKey) private var downloadQuality = DownloadStore.defaultQuality
    @Environment(DownloadStore.self) private var downloads
    @State private var confirmRemoveDownloads = false
    @AppStorage(PlaybackSettings.replayGainKey) private var replayGain = ReplayGainMode.off
    @AppStorage(AudioEffects.fadeKey) private var fade = 0.0
    @AppStorage(PlaybackSettings.lrclibKey) private var lrclib = false
    @AppStorage(PlaybackSettings.endlessKey) private var endless = true
    @AppStorage(DownloadStore.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(DownloadStore.autoFavoritesKey) private var autoFavorites = false
    @AppStorage(DownloadStore.prepareQueueKey) private var prepareQueue = false
    @AppStorage(DownloadStore.limitKey) private var limitGB = 0.0
    @State private var cacheSize: Int?
    @State private var probe: (account: String, request: UUID)?
    @State private var probeResult: (account: String, message: String)?
    @State private var connection = false
    @State private var confirmDisconnect = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var searchFocused = false

    private enum Shortcut: Hashable { case appearance, stats, group(GroupName) }
    @State private var shortcutDestination: Shortcut?

    private enum GroupName: String, CaseIterable, Hashable {
        case servers = "Серверы", streaming = "Качество потока", downloads = "Загрузки", sound = "Звук"
        case lyrics = "Текст песни", storage = "Хранилище", about = "О приложении"

        var title: String { String(localized: String.LocalizationValue(rawValue)) }
        var icon: String {
            switch self {
            case .servers: "server.rack"
            case .streaming: "waveform.path"
            case .downloads: "arrow.down.circle"
            case .sound: "slider.horizontal.3"
            case .lyrics: "quote.bubble"
            case .storage: "internaldrive"
            case .about: "info.circle"
            }
        }
    }

    private func groupHeading(_ group: GroupName) -> some View {
        Label(group.title, systemImage: group.icon)
            .font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
            .foregroundStyle(Theme.primary).textCase(nil).labelStyle(.titleAndIcon)
            .accessibilityAddTraits(.isHeader)
    }

    private func shortcut(_ title: String, icon: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.accent)
            Text(title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Theme.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(9)))
        .overlay { RoundedRectangle(cornerRadius: Theme.radius(9)).strokeBorder(Theme.divider, lineWidth: 0.7) }
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ titles: [String]) -> Bool {
        searchTerm.isEmpty || titles.contains { $0.localizedCaseInsensitiveContains(searchTerm) }
    }

    private var matchesAppearance: Bool {
        guard !searchTerm.isEmpty else { return true }
        var terms: [String.LocalizationValue] = ["Оформление", "Палитра интерфейса", "Акцентный цвет", "Тема", "Разделы главной",
            "Повышенный контраст", "Мой стиль", "Сохранить стиль", "Применить стиль", "Фон", "Плеер", "Углы", "Форма",
            "Скруглённый шрифт", "Альбомы сеткой", "Уменьшать обложку на паузе", "Свайп по обложке — смена трека", "Кнопка мини-плеера"]
        if UIApplication.shared.supportsAlternateIcons { terms.append("Иконка приложения") }
        #if !targetEnvironment(macCatalyst)
        terms.append("Виброотклик")
        #endif
        let names = terms.map { String(localized: $0) }
        return matches(names) || matches(Appearance.ThemeMode.allCases.map(\.title))
            || matches(Appearance.SurfacePalette.allCases.map(\.title)) || matches(Appearance.AccentChoice.allCases.map(\.title))
            || matches(Appearance.Corners.allCases.map(\.title)) || matches(Appearance.PlayerBackground.allCases.map(\.title))
    }

    private var matchesStats: Bool {
        matches([String(localized: "Статистика прослушиваний"), String(localized: "Время прослушивания"), String(localized: "Очистить статистику")])
    }

    private var shortcuts: some View {
        let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 236), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            if matchesAppearance {
                Button { shortcutDestination = .appearance } label: {
                    shortcut(String(localized: "Оформление"), icon: "paintpalette")
                }.accessibilityLabel(String(localized: "Оформление")).accessibilityIdentifier("settings.appearance")
            }
            if matchesStats {
                Button { shortcutDestination = .stats } label: {
                    shortcut(String(localized: "Статистика прослушиваний"), icon: "chart.bar")
                }.accessibilityLabel(String(localized: "Статистика прослушиваний")).accessibilityIdentifier("settings.stats")
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func searchTerms(for group: GroupName) -> [String] {
        let terms: [String.LocalizationValue] = switch group {
        case .servers: ["Подключить Navidrome", "Добавить сервер", "Подключить сервер", "Демоверсия", "Отключить текущий сервер"]
        case .streaming: ["Wi-Fi", "Сотовая сеть", "Качество"]
        case .downloads: ["Качество загрузок", "Готовить очередь для офлайна", "Скачивать любимые треки", "Лимит места", "Удалить все загрузки", "Скачано"]
        case .sound: ["Эквалайзер", "ReplayGain", "Выравнивание громкости", "Затухание между треками", "Бесконечное воспроизведение"]
        case .lyrics: ["Искать тексты в LRCLIB", "Размер текста песен", "Текст песни по центру"]
        case .storage: ["Кэш обложек", "Очистить кэш обложек"]
        case .about: ["Версия", "Язык", "Поддержка", "Политика конфиденциальности"]
        }
        var titles = [group.title] + terms.map { String(localized: $0) }
        #if !targetEnvironment(macCatalyst)
        if group == .downloads { titles.append(String(localized: "Только по Wi-Fi")) }
        #endif
        if group == .about { titles.append("OpenSubsonic API") }
        return titles
    }

    private func summary(for group: GroupName) -> String {
        switch group {
        case .servers: library.client?.credentials.server.host() ?? (library.isDemo ? String(localized: "Демоверсия") : String(localized: "Только на устройстве"))
        case .streaming: wifiQuality.title
        case .downloads: ByteCountFormatter.string(fromByteCount: Int64(downloads.totalSize), countStyle: .file)
        case .sound: String(localized: "Эквалайзер") + " · ReplayGain"
        case .lyrics: Appearance.shared.lyricsScale.formatted(.percent) + (lrclib ? " · LRCLIB" : "")
        case .storage: cacheSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…"
        case .about: Self.version
        }
    }

    private var lyricsControls: some View {
        @Bindable var look = Appearance.shared
        return Group {
            Stepper(value: $look.lyricsScale, in: 0.8...1.6, step: 0.1) {
                LabeledContent(String(localized: "Размер текста песен"), value: look.lyricsScale.formatted(.percent))
            }.accessibilityIdentifier("settings.lyrics-size")
            Toggle(String(localized: "Текст песни по центру"), isOn: $look.lyricsCentered)
        }
    }

    private func categoryButton(_ group: GroupName) -> some View {
        Button { shortcutDestination = .group(group) } label: {
            HStack(spacing: 12) {
                Image(systemName: group.icon).font(.body.weight(.medium)).frame(width: 32, height: 36)
                    .foregroundStyle(Theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                    Text(summary(for: group)).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
            }.foregroundStyle(Theme.primary).padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(group.title).accessibilityValue(summary(for: group))
            .accessibilityIdentifier("settings.group." + group.rawValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                CatalogSearchField(text: $query, focused: $searchFocused, prompt: String(localized: "Поиск по настройкам"),
                                   identifier: "settings.search", submit: { _ in })
                    .overlay { RoundedRectangle(cornerRadius: Theme.radius(8)).strokeBorder(searchFocused ? Theme.accent : Theme.divider).allowsHitTesting(false) }
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                if matchesAppearance || matchesStats {
                    Section { shortcuts }
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }
                if searchTerm.isEmpty { controls(for: .servers) }
                let groups = GroupName.allCases.filter { (!searchTerm.isEmpty || $0 != .servers) && matches(searchTerms(for: $0)) }
                if !groups.isEmpty {
                    Section {
                        ForEach(groups, id: \.self) { group in categoryButton(group) }
                    }.listRowBackground(Theme.surface)
                } else if !matchesAppearance && !matchesStats {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollContentBackground(.hidden).background(Theme.background)
            .navigationDestination(item: $shortcutDestination) { destination in
                switch destination {
                case .appearance: AppearanceSettingsView()
                case .stats: StatsView()
                case .group(let group):
                    Form { controls(for: group) }
                        .scrollContentBackground(.hidden).background(Theme.background)
                        .navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
                }
            }
            .navigationTitle(String(localized: "Настройки")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(GroupName.allCases, id: \.self) { group in
                            Button { shortcutDestination = .group(group) } label: { Label(group.title, systemImage: group.icon) }
                        }
                    } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel(String(localized: "Разделы настроек")).accessibilityIdentifier("settings.sections")
                }
                ToolbarItem(placement: .principal) {
                    Text(String(localized: "Настройки")).font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil)
                }
                ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Готово")) { dismiss() } }
            }
            .task { cacheSize = await ArtworkCache.shared.diskUsage() }
            .onChange(of: limitGB) { Task { await downloads.resumePending() } }
            .onChange(of: fade) { player.refreshAudioEffects() }
            .onChange(of: replayGain) { player.applyReplayGain() }
            .onChange(of: library.isConnected) { _, connected in if !connected && !library.isDemo { dismiss() } }
            .sheet(isPresented: $connection) {
                NavigationStack { ConnectionView() }
                    .appStores(library, player, downloads)
            }
            .confirmationDialog(String(localized: "Отключить сервер?"), isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button(String(localized: "Отключить"), role: .destructive) {
                    player.stop()
                    try? library.disconnect()
                }
            } message: { Text(String(localized: "Логин и пароль будут удалены с устройства. Загрузки этого сервера останутся.")) }
            .confirmationDialog(String(localized: "Удалить все загрузки?"), isPresented: $confirmRemoveDownloads, titleVisibility: .visible) {
                Button(String(localized: "Удалить"), role: .destructive) { downloads.removeAll() }
            } message: { if !library.pinnedPlaylists.isEmpty { Text(String(localized: "Закрепление плейлистов будет снято.")) } }
        }
    }

    @ViewBuilder private func controls(for group: GroupName) -> some View {
        switch group {
        case .servers:
            Section {
                ForEach(library.accounts, id: \.self) { account in
                    let parts = account.split(separator: "@", maxSplits: 1).map(String.init)
                    Button {
                        Task { await library.switchTo(account) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack").foregroundStyle(Theme.accent)
                                .frame(width: 36, height: 36).background(Theme.raised, in: RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(URL(string: parts.last ?? "")?.host() ?? account).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary)
                                Text(parts.first ?? "").font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if account == library.client?.credentials.account { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }.accessibilityAddTraits(account == library.client?.credentials.account ? .isSelected : [])
                        .accessibilityIdentifier(account == library.client?.credentials.account ? "settings.active-server" : "settings.saved-server")
                }
                if let client = library.client {
                    let credentials = client.credentials
                    Button(String(localized: "Проверить подключение")) {
                        let account = credentials.account
                        let request = UUID()
                        probe = (account, request)
                        probeResult = nil
                        Task {
                            let message: String
                            do {
                                _ = try await client.request("ping")
                                message = String(localized: "Navidrome отвечает. Вход выполнен.")
                            } catch { message = NavidromeClient.connectionMessage(error, server: credentials.server) }
                            guard probe?.request == request else { return }
                            probe = nil
                            if library.client?.credentials.account == account { probeResult = (account, message) }
                        }
                    }.disabled(probe?.account == credentials.account)
                    if probe?.account == credentials.account { ProgressView() }
                    if let probeResult, probeResult.account == credentials.account {
                        Text(probeResult.message).font(.callout).accessibilityIdentifier("settings.connection-result")
                    }
                    if credentials.isInsecure {
                        Label(String(localized: "Сервер использует HTTP. Подключайся через Tailscale или в доверенной локальной сети."), systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } else if library.isDemo {
                    Label(String(localized: "Демоверсия"), systemImage: "opticaldisc").foregroundStyle(Theme.primary)
                } else if library.onDeviceOnly {
                    Label(String(localized: "Только на устройстве"), systemImage: Device.icon).foregroundStyle(Theme.primary)
                }
                Button(library.isConnected ? String(localized: "Добавить сервер") : String(localized: "Подключить сервер")) { connection = true }
                    .accessibilityIdentifier("settings.connect-server")
                if library.isDemo {
                    Button(String(localized: "Перейти к своей музыке")) { player.stop(); library.useOnDevice(); dismiss() }
                        .accessibilityIdentifier("settings.exit-demo")
                } else if library.onDeviceOnly {
                    Button(String(localized: "Посмотреть демоверсию")) { player.stop(); library.useDemo(); dismiss() }
                        .accessibilityIdentifier("settings.demo")
                }
                if library.isConnected {
                    Button(String(localized: "Отключить текущий сервер"), role: .destructive) { confirmDisconnect = true }
                }
            } header: { if shortcutDestination == nil { groupHeading(.servers) } }
            .listRowBackground(Theme.surface)
        case .streaming:
            Section {
                // На Mac нет отдельного сотового потока.
                #if targetEnvironment(macCatalyst)
                Picker(String(localized: "Качество"), selection: $wifiQuality) { qualityOptions }

                #else
                Picker("Wi-Fi", selection: $wifiQuality) { qualityOptions }

                Picker(String(localized: "Сотовая сеть"), selection: $cellularQuality) { qualityOptions }
                #endif
            } footer: {
                Text(String(localized: "Оригинал сохраняет формат файла. Для экономии трафика или воспроизведения несовместимого формата выбери MP3. Новое качество действует со следующего трека."))
            }
            .listRowBackground(Theme.surface)
        case .downloads:
            Section {
                Picker(String(localized: "Качество загрузок"), selection: $downloadQuality) { qualityOptions }

                #if !targetEnvironment(macCatalyst)
                Toggle(String(localized: "Только по Wi-Fi"), isOn: $wifiOnly)
                #endif
                Toggle(String(localized: "Скачивать любимые треки"), isOn: $autoFavorites)
                Toggle(String(localized: "Готовить очередь для офлайна"), isOn: $prepareQueue)
                Picker(String(localized: "Лимит места"), selection: $limitGB) {
                    Text(String(localized: "Без лимита")).tag(0.0)
                    ForEach([1.0, 2, 5, 10, 20], id: \.self) { Text(String(localized: "\(Int($0)) ГБ")).tag($0) }
                }
                LabeledContent(String(localized: "Скачано"), value: "\(downloads.items.count) · \(ByteCountFormatter.string(fromByteCount: Int64(downloads.totalSize), countStyle: .file))")
                Button(String(localized: "Удалить все загрузки"), role: .destructive) { confirmRemoveDownloads = true }
                    .disabled(downloads.items.isEmpty && downloads.active.isEmpty && library.pinnedPlaylists.isEmpty)
            } footer: {
                Text(String(localized: "Скачанные треки играют без сети. Подготовка очереди сохраняет до трёх следующих треков на неограниченной сети, до 256 МБ. Ручные загрузки не удаляются."))
            }
            .listRowBackground(Theme.surface)
        case .sound:
            Section {
                NavigationLink { EqualizerView() } label: { Label(String(localized: "Эквалайзер"), systemImage: "slider.vertical.3") }
                    .accessibilityIdentifier("settings.equalizer")

                Picker(String(localized: "Выравнивание громкости"), selection: $replayGain) {
                    ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle(String(localized: "Бесконечное воспроизведение"), isOn: $endless)
                Picker(String(localized: "Затухание между треками"), selection: $fade) {
                    Text(String(localized: "Выключено")).tag(0.0)
                    ForEach([2.0, 4, 6, 8], id: \.self) { Text(String(localized: "\(Int($0)) с")).tag($0) }
                }
            } footer: {
                Text(String(localized: "ReplayGain использует метки громкости в файлах. Режим «По альбому» сохраняет разницу громкости между его треками. «Бесконечное воспроизведение» добавляет похожую музыку в конце очереди."))
            }
            .listRowBackground(Theme.surface)
        case .lyrics:
            Section {
                lyricsControls
                Toggle(String(localized: "Искать тексты в LRCLIB"), isOn: $lrclib)

            } footer: {
                Text(String(localized: "Если у Navidrome текста нет, он берётся из открытой базы lrclib.net. Туда уходят название, исполнитель и длительность трека."))
            }
            .listRowBackground(Theme.surface)
        case .storage:
            Section {
                LabeledContent(String(localized: "Кэш обложек"), value: cacheSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")

                Button(String(localized: "Очистить кэш обложек"), role: .destructive) {
                    Task { await ArtworkCache.shared.clear(); cacheSize = await ArtworkCache.shared.diskUsage() }
                }
            }
            .listRowBackground(Theme.surface)
        case .about:
            Section {
                LabeledContent(String(localized: "Версия"), value: Self.version)

                // Язык приложения iOS держит у себя: свой список внутри приложения разошёлся бы
                // с системным. Ведём человека прямо на нужный экран Настроек.
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    LabeledContent(String(localized: "Язык"), value: Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "ru")?.capitalized ?? "")
                }
                .accessibilityIdentifier("settings.language")
                Link(String(localized: "Поддержка"), destination: URL(string: "https://nocturne.razex.online/support")!)
                Link(String(localized: "Политика конфиденциальности"), destination: URL(string: "https://nocturne.razex.online/privacy")!)
                Link("OpenSubsonic API", destination: URL(string: "https://opensubsonic.netlify.app")!)
            }
            .listRowBackground(Theme.surface)
        }
    }

    @ViewBuilder private var qualityOptions: some View {
        ForEach(StreamQuality.allCases) { Text($0.title).tag($0) }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}
