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
    @State private var connection = false
    @State private var confirmDisconnect = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Shortcut: Hashable { case appearance, stats }
    @State private var shortcutDestination: Shortcut?

    private enum GroupName: String, CaseIterable {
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

    private var shortcuts: some View {
        let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 236), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            Button { shortcutDestination = .appearance } label: {
                shortcut(String(localized: "Оформление"), icon: "paintpalette")
            }.accessibilityIdentifier("settings.appearance")
            Button { shortcutDestination = .stats } label: {
                shortcut(String(localized: "Статистика прослушиваний"), icon: "chart.bar")
            }.accessibilityIdentifier("settings.stats")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        shortcuts.id(GroupName.servers)
                    }
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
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
                        if let credentials = library.client?.credentials {
                            if credentials.isInsecure {
                                Label(String(localized: "Соединение без шифрования (HTTP). Используй только в домашней сети."), systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        } else if library.isDemo {
                            Label(String(localized: "Демоверсия"), systemImage: "opticaldisc").foregroundStyle(Theme.primary)
                        } else if library.onDeviceOnly {
                            Label(String(localized: "Только на устройстве"), systemImage: Device.icon).foregroundStyle(Theme.primary)
                        }
                        Button(library.isConnected ? String(localized: "Добавить сервер") : String(localized: "Подключить Navidrome")) { connection = true }
                        if library.isConnected {
                            Button(String(localized: "Отключить текущий сервер"), role: .destructive) { confirmDisconnect = true }
                        }
                    } header: { groupHeading(.servers) }
                    .listRowBackground(Theme.surface)
                    Section {
                        // На Mac нет отдельного сотового потока.
                        #if targetEnvironment(macCatalyst)
                        Picker(String(localized: "Качество"), selection: $wifiQuality) { qualityOptions }
                            .id(GroupName.streaming)
                        #else
                        Picker("Wi-Fi", selection: $wifiQuality) { qualityOptions }
                            .id(GroupName.streaming)
                        Picker(String(localized: "Сотовая сеть"), selection: $cellularQuality) { qualityOptions }
                        #endif
                    } header: { groupHeading(.streaming) } footer: {
                        Text(String(localized: "Оригинал передаёт файл без перекодирования: FLAC и ALAC звучат лучше, но занимают в 3–5 раз больше трафика. Форматы, которые \(Device.name) не воспроизводит (например, OGG), выбирай только с MP3. Новое качество применяется со следующего трека."))
                    }
                    .listRowBackground(Theme.surface)
                    Section {
                        Picker(String(localized: "Качество загрузок"), selection: $downloadQuality) { qualityOptions }
                            .id(GroupName.downloads)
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
                    } header: { groupHeading(.downloads) } footer: {
                        Text(String(localized: "Скачанные треки играют без сети. Подготовка очереди сохраняет до трёх следующих треков на неограниченной сети, до 256 МБ. Ручные загрузки не удаляются."))
                    }
                    .listRowBackground(Theme.surface)
                    Section {
                        NavigationLink { EqualizerView() } label: { Label(String(localized: "Эквалайзер"), systemImage: "slider.vertical.3") }
                            .id(GroupName.sound)
                        Picker(String(localized: "Выравнивание громкости"), selection: $replayGain) {
                            ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle(String(localized: "Бесконечное воспроизведение"), isOn: $endless)
                        Picker(String(localized: "Затухание между треками"), selection: $fade) {
                            Text(String(localized: "Выключено")).tag(0.0)
                            ForEach([2.0, 4, 6, 8], id: \.self) { Text(String(localized: "\(Int($0)) с")).tag($0) }
                        }
                    } header: { groupHeading(.sound) } footer: {
                        Text(String(localized: "ReplayGain выравнивает громкость по тегам файлов: «по треку» для перемешанных очередей, «по альбому» сохраняет задуманную разницу между треками, «авто» выбирает сам. Бесконечное воспроизведение: очередь кончилась — дальше играет похожая музыка. Таймер сна плавно затихает за последние полминуты."))
                    }
                    .listRowBackground(Theme.surface)
                    Section {
                        Toggle(String(localized: "Искать тексты в LRCLIB"), isOn: $lrclib)
                            .id(GroupName.lyrics)
                    } header: { groupHeading(.lyrics) } footer: {
                        Text(String(localized: "Если у Navidrome текста нет, он берётся из открытой базы lrclib.net. Туда уходят название, исполнитель и длительность трека."))
                    }
                    .listRowBackground(Theme.surface)
                    Section {
                        LabeledContent(String(localized: "Кэш обложек"), value: cacheSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")
                            .id(GroupName.storage)
                        Button(String(localized: "Очистить кэш обложек"), role: .destructive) {
                            Task { await ArtworkCache.shared.clear(); cacheSize = await ArtworkCache.shared.diskUsage() }
                        }
                    } header: { groupHeading(.storage) }
                    .listRowBackground(Theme.surface)
                    Section {
                        LabeledContent(String(localized: "Версия"), value: Self.version)
                            .id(GroupName.about)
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
                    } header: { groupHeading(.about) }
                    .listRowBackground(Theme.surface)
                }
                .scrollContentBackground(.hidden).background(Theme.background)
                .navigationDestination(item: $shortcutDestination) { shortcut in
                    switch shortcut {
                    case .appearance: AppearanceSettingsView()
                    case .stats: StatsView()
                    }
                }
                .navigationTitle(String(localized: "Настройки")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            ForEach(GroupName.allCases, id: \.self) { group in
                                Button {
                                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(group, anchor: .top) }
                                } label: { Label(group.title, systemImage: group.icon) }
                            }
                        } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel(String(localized: "Разделы настроек"))
                        .accessibilityIdentifier("settings.sections")
                    }
                    ToolbarItem(placement: .principal) {
                        Text(String(localized: "Настройки")).font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil)
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Готово")) { dismiss() } }
                }
            }
            .task { cacheSize = await ArtworkCache.shared.diskUsage() }
            .onChange(of: limitGB) { Task { await downloads.resumePending() } }
            .onChange(of: library.isConnected) { _, connected in if !connected && !library.isDemo { dismiss() } }
            .sheet(isPresented: $connection) { ConnectionView(isInitial: false, adding: true) }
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

    @ViewBuilder private var qualityOptions: some View {
        ForEach(StreamQuality.allCases) { Text($0.title).tag($0) }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}
