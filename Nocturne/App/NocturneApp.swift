import SwiftUI

@main
struct NocturneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var library = LibraryStore.shared
    @State private var player = PlayerStore.shared
    @State private var downloads = DownloadStore.shared
    var body: some Scene {
        WindowGroup {
            RootView().environment(library).environment(player).environment(downloads)
        }
    }
}

extension View {
    /// Mac Catalyst does not always carry the observable stores into a presented sheet, so every
    /// modal gets them handed over explicitly. Harmless on iOS: it re-installs the same objects.
    func appStores(_ library: LibraryStore, _ player: PlayerStore, _ downloads: DownloadStore) -> some View {
        environment(library).environment(player).environment(downloads)
            .modifier(PresentedAppearance())
    }
}

struct RootView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @State private var settings = false
    @State private var fullPlayer = false
    @State private var pendingPlaylist: PlaylistReturn?
    @State private var pendingAlbum: PlayerAlbumDestination?
    @State private var libraryPath = NavigationPath()
    @State private var selectedTab = 0
    @State private var downloadsNavigation = 0
    @State private var sideQueue = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    #if targetEnvironment(macCatalyst)
    @State private var macSection = MacSection.home
    #endif
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        @Bindable var player = player
        Group {
            if library.startMode != .welcome {
                VStack(spacing: 0) {
                    if library.isOffline { offlineHeader }
                    if let remote = player.remoteQueue { RemoteQueueBanner(remote: remote) }
                    #if targetEnvironment(macCatalyst)
                    MacLibraryShell(section: $macSection, settings: $settings, path: $libraryPath, openPlayer: { fullPlayer = true })
                    #else
                    mobileLibrary
                        .inspector(isPresented: $sideQueue) {
                            QueueView(onClose: { sideQueue = false }).appStores(library, player, downloads)
                                .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
                        }
                    #endif
                }
                .id(library.client?.credentials.account ?? (library.isDemo ? "demo" : "device"))
                .task { if !library.isLoading { await library.refresh() } }
                .animation(.default, value: player.network.isOnline)
                .animation(.default, value: player.remoteQueue?.changed)
            } else { WelcomeView() }
        }
        .task(id: library.client?.credentials.account ?? library.startMode.rawValue) {
            downloads.use(library.client)
            if downloads.network == nil { downloads.network = player.network }
            // Files on the phone first, then offline copies of server tracks.
            player.localFile = { [downloads] id in LocalLibrary.shared.url(for: id) ?? downloads.localURL(for: id) }
            player.use(library.client)
            if let client = library.client { player.restore(client: client) } else if library.onDeviceOnly { player.restoreOnDevice() }
            await player.checkRemoteQueue(client: library.client)
        }
        .task { await ArtworkCache.shared.trim() }
        .task { await LocalLibrary.shared.scan() }
        .onOpenURL { url in
            // Audio files shared to the app ("Open in Nocturne Player") go to the on-device library.
            if url.isFileURL {
                Task {
                    if url.pathExtension.lowercased() == PlaylistArchive.fileExtension {
                        await importPortablePlaylist(url, library: library, player: player)
                        return
                    }
                    let result = await LocalLibrary.shared.importItems([url])
                    player.show(result.message)
                }
                return
            }
            // nocturne://player — from the widget and Siri results.
            if url.scheme == "nocturne", url.host() == "player", player.current != nil { fullPlayer = true }
        }
        .onChange(of: library.starredSongs) { _, songs in
            if UserDefaults.standard.bool(forKey: DownloadStore.autoFavoritesKey) { downloads.download(songs) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange),
                   NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification))
            .receive(on: RunLoop.main)) { _ in ListeningYearSeason.shared.refresh() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { player.save(force: true); return }
            ListeningYearSeason.shared.refresh()
            Task { await downloads.resumePending() }
            // Maybe the music went on on a computer meanwhile.
            Task { await player.checkRemoteQueue(client: library.client) }
            // Files may have been added in Finder/Files meanwhile; the server may be back.
            Task { await LocalLibrary.shared.scan() }
            if library.isOffline { Task { await library.refresh() } }
            else { Task { await library.refreshPinnedPlaylists() } }
        }
        #if DEBUG
        .task {
            // UI check of web import without typing: `--open-browser <url>`.
            let arguments = ProcessInfo.processInfo.arguments
            guard let flag = arguments.firstIndex(of: "--open-browser"), arguments.count > flag + 1,
                  let url = URL(string: arguments[flag + 1]) else { return }
            AddMusicCoordinator.shared.browserStart = url
            AddMusicCoordinator.shared.request = .browser
        }
        .task {
            // Threading self-check (`--check-threading`): SwiftUI's async renderer resolves dynamic colours
            // off the main thread; doing the same here must not trip Swift's isolation checks.
            guard ProcessInfo.processInfo.arguments.contains("--check-threading") else { return }
            let colors = [Theme.background, Theme.surface, Theme.primary, Theme.secondary, Theme.onAccent, Theme.accent].map { UIColor($0) }
            DispatchQueue.global().async {
                for color in colors {
                    for style in [UIUserInterfaceStyle.light, .dark] { _ = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)) }
                }
            }
        }
        .task {
            // Layout check without a server: `--demo --demo-player` opens the full player with a stub track.
            guard ProcessInfo.processInfo.arguments.contains("--demo-player") else { return }
            player.preview([Song(id: "demo-track", title: "Очень длинное название трека для проверки переноса", artist: "Свет внутри",
                                 album: String(localized: "Параллели"), albumId: "demo-0", coverArt: "demo-0", duration: 214)])
            fullPlayer = true
        }
        #endif
        .sheet(item: $player.informationSong) { SongInformationView(song: $0).appStores(library, player, downloads) }
        .sheet(isPresented: $settings) { SettingsView().appStores(library, player, downloads) }
        .addMusicPresenter()
        .presentPlayer(isPresented: $fullPlayer, onDismiss: finishPlayerNavigation) {
            PlayerView(onClose: { fullPlayer = false }, openAlbum: { album in
                pendingAlbum = album
                fullPlayer = false
            }, openSourcePlaylist: {
                guard let track = player.queue.current?.playlistTrack, player.sourcePlaylist(in: library) != nil else { return }
                pendingPlaylist = PlaylistReturn(track: track)
                fullPlayer = false
            }).appStores(library, player, downloads)
        }
        .onChange(of: library.client?.credentials.account) { _, _ in
            pendingPlaylist = nil
            pendingAlbum = nil
            libraryPath = NavigationPath()
        }
        .alert(String(localized: "Воспроизведение"), isPresented: Binding(get: { player.error != nil && !fullPlayer && player.informationSong == nil }, set: { if !$0 { player.error = nil } })) {
            Button(String(localized: "Понятно")) { player.error = nil }
        } message: { Text(player.error ?? "") }
        .background {
            AppearanceWindowStyle(mode: Appearance.shared.theme)
                .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .preferredColorScheme(Appearance.shared.colorScheme)
        .fontDesign(Appearance.shared.roundedFont ? .rounded : .default)
        .tint(Theme.accent)
        .onChange(of: WidgetAccentPair(color: Theme.accent), initial: true) { _, pair in pair.syncIfNeeded() }
        .overlay(alignment: .top) { if let notice = player.notice, !fullPlayer { Toast(text: notice).padding(.top, 8) } }
        .animation(.spring(duration: 0.3), value: player.notice)
    }

    private func finishPlayerNavigation() {
        if let album = pendingAlbum {
            pendingAlbum = nil
            #if !targetEnvironment(macCatalyst)
            selectedTab = 1
            #endif
            switch album {
            case .server(let remote):
                #if targetEnvironment(macCatalyst)
                macSection = .library(.albums)
                #endif
                libraryPath = NavigationPath([remote])
            case .device(let local):
                #if targetEnvironment(macCatalyst)
                macSection = .library(.device)
                #endif
                libraryPath = NavigationPath([local])
            }
            return
        }
        guard let destination = pendingPlaylist else { return }
        pendingPlaylist = nil
        #if targetEnvironment(macCatalyst)
        macSection = .library(.playlists)
        #else
        selectedTab = 1
        #endif
        libraryPath = NavigationPath([destination])
    }

    private var offlineHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
            Text(player.network.isOnline ? String(localized: "Нет связи с сервером") : String(localized: "Нет сети"))
            Spacer()
            if !downloads.items.isEmpty {
                Button(String(localized: "Загрузки")) {
                    UserDefaults.standard.set(LibraryView.Category.downloads.rawValue, forKey: "library.category")
                    #if targetEnvironment(macCatalyst)
                    libraryPath = NavigationPath()
                    macSection = .library(.downloads)
                    #else
                    libraryPath = NavigationPath()
                    downloadsNavigation += 1
                    selectedTab = 1
                    #endif
                }.foregroundStyle(Theme.accent).accessibilityIdentifier("offline.downloads")
            }
        }.font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 16).frame(minHeight: 36)
            .background(Theme.surface, ignoresSafeAreaEdges: [])
    }

    #if !targetEnvironment(macCatalyst)
    private var openSideQueue: (() -> Void)? {
        sizeClass == .regular ? { sideQueue.toggle() } : nil
    }
    @ViewBuilder private var mobileLibrary: some View {
        if #available(iOS 26.1, *), !reduceTransparency {
            tabs(nativeAccessory: true)
                .tabViewBottomAccessory(isEnabled: player.current != nil) { MiniPlayer(nativeAccessory: true, openQueue: openSideQueue, open: { fullPlayer = true }) }
        } else if #available(iOS 26.0, *), !reduceTransparency {
            tabs(nativeAccessory: true)
                .tabViewBottomAccessory {
                    if player.current != nil { MiniPlayer(nativeAccessory: true, openQueue: openSideQueue, open: { fullPlayer = true }) }
                }
        } else {
            tabs(nativeAccessory: false)
        }
    }

    private func tabs(nativeAccessory: Bool) -> some View {
        TabView(selection: $selectedTab) {
            NavigationStack { HomeView(settings: $settings, openLibrary: {
                UserDefaults.standard.set(LibraryView.Category.albums.rawValue, forKey: "library.category")
                libraryPath = NavigationPath()
                selectedTab = 1
            }, openQueue: openSideQueue) }
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyMiniPlayer(enabled: !nativeAccessory) }
                .tabItem { Label(String(localized: "Обзор"), systemImage: "house") }.tag(0)
            NavigationStack(path: $libraryPath) {
                LibraryView().navigationDestination(for: PlaylistReturn.self) { $0.destination(in: library) }
                    .navigationDestination(for: DeviceAlbum.self) { DeviceAlbumView(album: $0) }
            }.id(downloadsNavigation)
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyMiniPlayer(enabled: !nativeAccessory) }
                .tabItem { Label(String(localized: "Медиатека"), systemImage: "square.stack.fill") }.tag(1)
            NavigationStack { SearchView() }
                .safeAreaInset(edge: .bottom, spacing: 0) { legacyMiniPlayer(enabled: !nativeAccessory) }
                .tabItem { Label(String(localized: "Поиск"), systemImage: "magnifyingglass") }.tag(2)
        }
    }

    @ViewBuilder private func legacyMiniPlayer(enabled: Bool) -> some View {
        if enabled, player.current != nil {
            MiniPlayer(openQueue: openSideQueue, open: { fullPlayer = true }).padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
    #endif
}

private extension View {
    @ViewBuilder func presentPlayer<Content: View>(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void,
                                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        #if targetEnvironment(macCatalyst)
        // Встроенный в окно плеер получает его настоящую ширину и сохраняет единственное окно Mac.
        self.disabled(isPresented.wrappedValue).accessibilityHidden(isPresented.wrappedValue)
            .overlay { if isPresented.wrappedValue { content().background(Theme.background) } }
            .onChange(of: isPresented.wrappedValue) { _, shown in if !shown { onDismiss() } }
        #else
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }
}

private struct PlaylistReturn: Hashable {
    let track: PlaybackQueue.PlaylistTrack
    // Повторный переход к той же песне снова прокручивает список, даже если вкладка уже открыта.
    let request = UUID()

    @MainActor @ViewBuilder func destination(in library: LibraryStore) -> some View {
        if let playlist = library.visiblePlaylists.first(where: { $0.id == track.playlistID }) {
            PlaylistDetailView(playlist: playlist, focusedTrack: track)
        } else {
            ContentUnavailableView(String(localized: "Плейлист недоступен"), systemImage: "music.note.list")
        }
    }
}

#if targetEnvironment(macCatalyst)
// Отдельная оболочка Mac использует те же экраны и хранилища, что и iPhone.
// Навигация по разделам не должна пересоздавать аудиодвижок или плеер.
enum MacSection: Hashable {
    case home, search, library(LibraryView.Category), playlist(String)
}

struct MacLibraryShell: View {
    @Binding var section: MacSection
    @Binding var settings: Bool
    @Binding var path: NavigationPath
    let openPlayer: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var showingQueue = false
    @State private var showingSidebar = true
    @State private var creatingPlaylist = false
    @State private var playlistName = ""

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { layout in
                let canShowBothPanels = layout.size.width >= 1050
                HStack(spacing: 0) {
                    if showingSidebar && (!showingQueue || canShowBothPanels) {
                        sidebar.frame(width: showingQueue || layout.size.width < 950 ? 224 : 270)
                        Divider()
                    }
                    NavigationStack(path: $path) {
                        Group {
                            switch section {
                            case .home: HomeView(settings: $settings, openLibrary: { section = .library(.albums) }, openQueue: { showingQueue = true; if !canShowBothPanels { showingSidebar = false } })
                            case .search: SearchView()
                            case .library(let category): LibraryView(categoryOverride: category)
                            case .playlist(let id):
                                if let playlist = library.visiblePlaylists.first(where: { $0.id == id }) {
                                    PlaylistDetailView(playlist: playlist)
                                } else {
                                    ContentUnavailableView(String(localized: "Плейлистов пока нет"), systemImage: "music.note.list")
                                }
                            }
                        }
                        .navigationDestination(for: PlaylistReturn.self) { $0.destination(in: library) }
                        .navigationDestination(for: DeviceAlbum.self) { DeviceAlbumView(album: $0) }
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    if showingQueue && !canShowBothPanels {
                                        showingQueue = false; showingSidebar = true
                                    } else { showingSidebar.toggle() }
                                } label: { Image(systemName: "sidebar.left") }
                                    .accessibilityLabel(String(localized: "Боковая панель"))
                            }
                        }
                    }.id(section)
                    if showingQueue {
                        Divider()
                        QueueView(onClose: { showingQueue = false }).frame(width: min(340, max(280, layout.size.width * 0.30)))
                    }
                }
            }
            Divider()
            MacPlayerBar(openQueue: { showingQueue.toggle() }, open: openPlayer)
        }
        .background(Theme.background)
        .onChange(of: library.visiblePlaylists.map(\.id)) { _, ids in
            if case .playlist(let id) = section, !ids.contains(id) { path = NavigationPath(); section = .library(.playlists) }
        }
        .task {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                scene.sizeRestrictions?.minimumSize = CGSize(width: 760, height: 580)
            }
        }
        .alert(String(localized: "Новый плейлист"), isPresented: $creatingPlaylist) {
            TextField(String(localized: "Название"), text: $playlistName)
            Button(String(localized: "Создать")) {
                let name = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task {
                    do { try await library.createPlaylist(name: name, songs: []) }
                    catch { player.error = LibraryStore.message(error) }
                }
            }
            Button(String(localized: "Отмена"), role: .cancel) {}
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button { if !path.isEmpty { path.removeLast() } } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 36)
                }.disabled(path.isEmpty).accessibilityLabel(String(localized: "Назад"))
                Text("NOCTURNE PLAYER").font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil)
                    .tracking(2).foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    navigationButton(.home, String(localized: "Обзор"), "house", id: "home")
                        .keyboardShortcut("1", modifiers: .command)
                    navigationButton(.search, String(localized: "Поиск"), "magnifyingglass", id: "search")
                        .keyboardShortcut("f", modifiers: .command)
                    navigationButton(.library(.device), String(localized: "На компьютере"), "desktopcomputer", id: "device")
                    navigationButton(.library(.downloads), String(localized: "Загрузки"), "arrow.down.circle", id: "downloads")
                    if library.onDeviceOnly {
                        navigationButton(.library(.playlists), String(localized: "Плейлисты"), "music.note.list", id: "playlists")
                        navigationButton(.library(.songs), String(localized: "Избранное"), "heart", id: "favorites")
                    }
                    if library.client != nil || library.isDemo {
                        if !library.isOffline || !library.albums.isEmpty {
                            navigationButton(.library(.albums), String(localized: "Альбомы"), "square.stack", id: "albums")
                        }
                        if !library.isOffline {
                            navigationButton(.library(.artists), String(localized: "Артисты"), "person.2", id: "artists")
                        }
                        navigationButton(.library(.playlists), String(localized: "Плейлисты"), "music.note.list", id: "playlists")
                        navigationButton(.library(.songs), String(localized: "Избранное"), "heart", id: "favorites")
                        if !library.isOffline {
                            navigationButton(.library(.genres), String(localized: "Жанры"), "guitars", id: "genres")
                            navigationButton(.library(.radio), String(localized: "Радио"), "antenna.radiowaves.left.and.right", id: "radio")
                        }
                        HStack {
                            Text(String(localized: "Плейлисты")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                            Spacer()
                            Button { playlistName = ""; creatingPlaylist = true } label: {
                                Image(systemName: "plus").frame(width: 30, height: 30)
                            }.disabled(!library.isConnected || library.isOffline)
                                .accessibilityLabel(String(localized: "Новый плейлист"))
                        }.padding(.horizontal, 14).padding(.top, 22).padding(.bottom, 6)
                        ForEach(library.visiblePlaylists) { playlist in
                            navigationButton(.playlist(playlist.id), playlist.name, "music.note.list", id: "playlist.\(playlist.id)")
                        }
                    }
                }.padding(.horizontal, 8)
            }
            VStack(spacing: 3) {
                AddMusicMenu(showsTitle: true).padding(.horizontal, 14).padding(.vertical, 8)
                Button { Task { await library.refresh(forceNewTracks: true) } } label: {
                    sidebarLabel(String(localized: "Обновить"), "arrow.clockwise")
                }.disabled(library.isLoading).keyboardShortcut("r", modifiers: .command)
                Button { settings = true } label: {
                    sidebarLabel(String(localized: "Настройки"), "gearshape")
                }.keyboardShortcut(",", modifiers: .command).accessibilityIdentifier("mac.settings")
            }.padding(8)
        }
        .font(.system(size: 17))
        .buttonStyle(.plain)
        .foregroundStyle(Theme.primary)
        .background(Theme.surface)
    }

    private func sidebarLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 22)
            Text(title).lineLimit(1)
            Spacer(minLength: 0)
        }.padding(.horizontal, 14).frame(minHeight: 36).contentShape(Rectangle())
    }

    private func navigationButton(_ destination: MacSection, _ title: String, _ icon: String, id: String) -> some View {
        Button { path = NavigationPath(); section = destination } label: {
            sidebarLabel(title, icon)
                .foregroundStyle(section == destination ? Theme.accent : Theme.primary)
                .background(section == destination ? Theme.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: Theme.radius(8)))
        }
        .accessibilityAddTraits(section == destination ? .isSelected : [])
        .accessibilityIdentifier("mac.sidebar.\(id)")
    }
}
#endif

private struct WelcomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @State private var showServer = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                NocturneBrandIcon(size: 64).accessibilityHidden(true)
                Text(verbatim: "Nocturne Player")
                    .font(Theme.listeningMono(.largeTitle, weight: .bold)).fontDesign(nil)
                    .accessibilityAddTraits(.isHeader)
                Text(String(localized: "Слушай музыку с устройства или по прямой ссылке. Если у тебя есть свой музыкальный сервер, его можно подключить сейчас или позже в настройках."))
                    .font(.body).foregroundStyle(Theme.secondary)
                VStack(spacing: 12) {
                    Button { library.useOnDevice() } label: {
                        actionLabel(String(localized: "Начать без сервера"), icon: "music.note")
                    }
                    .buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent)
                    .accessibilityIdentifier("welcome.device")
                    Button { showServer = true } label: {
                        actionLabel(String(localized: "Подключить сервер"), icon: "server.rack")
                    }
                    .buttonStyle(.bordered).accessibilityIdentifier("welcome.server")
                    Button { library.useDemo() } label: {
                        Text(String(localized: "Посмотреть демоверсию"))
                            .font(.body).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.plain).foregroundStyle(Theme.accent).accessibilityIdentifier("welcome.demo")
                }
            }
            .padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .sheet(isPresented: $showServer) {
            NavigationStack { ConnectionView() }.appStores(library, player, downloads)
        }
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
    }
}

struct ConnectionView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    private var httpHint: (text: String, blocksConnection: Bool)? {
        guard let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        if let issue = Credentials.addressIssue(for: url) {
            if case .insecureHTTP = issue { return (issue.localizedDescription, true) }
        } else if Credentials.magicDNSHost(for: url) != nil {
            return (String(localized: "Включи Tailscale на этом устройстве. Укажи порт и путь Navidrome, если они есть в адресе сервера."), false)
        }
        return nil
    }

    var body: some View {
        let hint = httpHint
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(String(localized: "Введи адрес и данные для входа в свою медиатеку Navidrome или Subsonic."))
                    .font(.body).foregroundStyle(Theme.secondary)
                VStack(alignment: .leading, spacing: 16) {
                    field(String(localized: "Адрес сервера")) { TextField("https://music.example.com", text: $server).keyboardType(.URL).textContentType(.URL) }
                    if let hint {
                        Text(hint.text).font(.callout).foregroundStyle(Theme.secondary)
                            .accessibilityIdentifier("connection.addressHint")
                    }
                    field(String(localized: "Логин")) { TextField(String(localized: "Имя пользователя"), text: $username).textContentType(.username) }
                    field(String(localized: "Пароль")) { SecureField(String(localized: "Пароль Navidrome"), text: $password).textContentType(.password) }
                }.textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                if let error { Text(error).font(.callout).foregroundStyle(.red).accessibilityIdentifier("connection.error") }
                Button {
                    busy = true; error = nil
                    let submittedServer = server
                    Task {
                        do {
                            try await library.connect(server: submittedServer, username: username, password: password)
                            password = ""
                            dismiss()
                        } catch {
                            if server == submittedServer { self.error = NavidromeClient.connectionMessage(error, server: URL(string: submittedServer)) }
                        }
                        busy = false
                    }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(Theme.onAccent) }
                        else { Text(String(localized: "Подключиться")).fontWeight(.semibold) }
                    }.frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent)
                    .accessibilityIdentifier("connection.submit")
                    .disabled(busy || hint?.blocksConnection == true || server.isEmpty || username.isEmpty || password.isEmpty)
                Label(String(localized: "Пароль хранится в Связке ключей на этом устройстве."), systemImage: "lock.shield")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }.padding(24).frame(maxWidth: 520, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(String(localized: "Подключить сервер")).navigationBarTitleDisplayMode(.inline)
        .onChange(of: server) { error = nil }
        .onChange(of: username) { error = nil }
        .onChange(of: password) { error = nil }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(String(localized: "Закрыть")) { dismiss() }.disabled(busy)
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.secondary)
            content().padding(14).frame(minHeight: 48)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(10)))
                .overlay { RoundedRectangle(cornerRadius: Theme.radius(10)).strokeBorder(Theme.divider).allowsHitTesting(false) }
        }
    }
}

/// "Continue from another device": the song and the second where it stopped there.
private struct RemoteQueueBanner: View {
    let remote: PlayQueue
    @Environment(PlayerStore.self) private var player

    private var song: Song? { remote.selectedSong }
    private var fromComputer: Bool { remote.changedBy == "NocturneDesktop" || remote.changedBy?.hasPrefix("NocturneDesktop-") == true }
    private var time: String {
        let seconds = Int(remote.positionSeconds)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: fromComputer ? "desktopcomputer" : "iphone")
                .font(.title3).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(fromComputer ? String(localized: "Играло на компьютере") : String(localized: "Играло на другом устройстве"))
                    .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                if let song {
                    Text(String(localized: "«\(song.title)», с \(time)"))
                        .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button(String(localized: "Продолжить")) { player.acceptRemoteQueue() }
                .buttonStyle(.borderedProminent).controlSize(.small).tint(Theme.accent).foregroundStyle(Theme.onAccent)
            Button { player.dismissRemoteQueue() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Theme.secondary)
                .accessibilityLabel(String(localized: "Закрыть"))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.thinMaterial)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
