import SwiftUI

struct HomeView: View {
    @Binding var settings: Bool
    var openLibrary: (() -> Void)?
    var openQueue: (() -> Void)?
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var homeQueue = false

    private var featured: Album? {
        if let song = player.current, let id = song.albumId, let name = song.album {
            if let album = library.albums.first(where: { $0.id == id }) ?? library.recentlyPlayed.first(where: { $0.id == id }) {
                return album
            }
            if library.isConnected, !LocalLibrary.isLocal(id) { return Album(id: id, name: name, artist: song.artist, coverArt: song.coverArt) }
        }
        return library.recentlyPlayed.first ?? library.albums.first
    }

    private func showQueue() {
        if let openQueue { openQueue() } else { homeQueue = true }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let pad: CGFloat = width >= 700 ? 28 : 18
            let wide = width >= 920 && !typeSize.isAccessibilitySize
            let tileWidth = min(300, max(120, width * (wide ? 0.28 : 0.44)))
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    ListeningWordmark()
                    Spacer(minLength: 2)
                    #if !targetEnvironment(macCatalyst)
                    if !library.onDeviceOnly { AddMusicMenu().frame(minWidth: 40, minHeight: 44) }
                    Button { settings = true } label: { Image(systemName: "gearshape").frame(width: 40, height: 44) }
                        .accessibilityLabel(String(localized: "Настройки"))
                    #endif
                    if !library.onDeviceOnly {
                        Button(action: showQueue) { Image(systemName: "text.line.first.and.arrowtriangle.forward").frame(width: 44, height: 44) }
                            .accessibilityLabel(String(localized: "Очередь")).accessibilityIdentifier("home.queue")
                    }
                }.buttonStyle(.plain).foregroundStyle(Theme.secondary).padding(.horizontal, pad)
                    .frame(minHeight: 50).background(Theme.background)
                Rectangle().fill(Theme.divider).frame(height: 0.5).accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let year = ListeningYearSeason.shared.hintYear { ListeningYearLink(year: year) }
                        if library.onDeviceOnly {
                            DeviceListeningOverview(wide: wide, openQueue: showQueue)
                        } else {
                            serverContent(wide: wide, tileWidth: tileWidth, queueWidth: min(330, width * 0.30),
                                          featureHeight: min(440, max(292, geometry.size.height * (wide ? 0.51 : 0.49))))
                        }
                    }.padding(.horizontal, pad).padding(.top, 15).padding(.bottom, 24)
                }.refreshable {
                    if library.onDeviceOnly { await LocalLibrary.shared.scan() }
                    else { await library.refresh(forceNewTracks: true) }
                }
            }
        }
        .background(Theme.background)
        #if !targetEnvironment(macCatalyst)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
        .sheet(isPresented: $homeQueue) {
            QueueView(onClose: { homeQueue = false }).appStores(library, player, DownloadStore.shared)
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private func serverContent(wide: Bool, tileWidth: CGFloat, queueWidth: CGFloat, featureHeight: CGFloat) -> some View {
        if let featured {
            HStack(alignment: .top, spacing: 24) {
                HomeFeature(album: featured, recent: library.recentlyPlayed.contains { $0.id == featured.id },
                            height: featureHeight)
                if wide { queuePreview.frame(width: queueWidth) }
            }
        }
        if library.isOffline { OfflineHomeSection() }
        if library.isLoading && library.albums.isEmpty && !library.isOffline { ProgressView().frame(maxWidth: .infinity).padding(40) }
        if let error = library.error, !library.isOffline {
            VStack(alignment: .leading, spacing: 12) {
                Text(error).foregroundStyle(Theme.secondary)
                Button(String(localized: "Повторить")) { Task { await library.refresh() } }
            }
        }
        ForEach(visibleSections) { section in
            homeSection(section, carouselWidth: tileWidth)
        }
        if library.isDemo {
            Button { settings = true } label: {
                Label(String(localized: "Демоверсия · Подключить Navidrome"), systemImage: "server.rack")
                    .font(.subheadline).foregroundStyle(Theme.secondary).frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
        if library.albums.isEmpty && !library.isLoading && library.error == nil && library.client != nil && !library.isOffline {
            ContentUnavailableView(String(localized: "Здесь пока тихо"), systemImage: "music.note", description: Text(String(localized: "Добавь музыку в Navidrome и обнови медиатеку.")))
        }
    }

    private var queuePreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "На очереди")).font(Theme.listeningMono(.title2, weight: .semibold)).fontDesign(nil)
                Spacer()
                Text(player.queue.upcoming.count, format: .number).foregroundStyle(Theme.secondary)
            }
            ForEach(player.queue.upcoming.prefix(4)) { entry in
                SongRow(song: entry.song) { player.select(entry.id) }
            }
            if player.queue.upcoming.isEmpty { Text(String(localized: "Очередь пуста")).font(.subheadline).foregroundStyle(Theme.secondary) }
            Button(action: showQueue) { Label(String(localized: "Управлять очередью"), systemImage: "list.bullet").frame(minHeight: 44) }
        }
    }
}

private struct ListeningWordmark: View {
    var body: some View {
        HStack(spacing: 6) {
            NocturneBrandIcon(size: 28)
            HStack(spacing: 0) {
                Text(verbatim: "Nocturne ").foregroundStyle(Theme.primary)
                Text(verbatim: "Player").foregroundStyle(Theme.secondary)
            }.font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil).tracking(-1)
                .lineLimit(1).minimumScaleFactor(0.7)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Nocturne Player").accessibilityAddTraits(.isHeader)
    }
}

private struct HomeFeature: View {
    let album: Album
    let recent: Bool
    let height: CGFloat
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loading = false

    private var inPlayer: Bool { player.current?.albumId == album.id }
    private var title: String {
        if inPlayer { return player.isPlaying ? String(localized: "Пауза") : String(localized: "Продолжить") }
        return String(localized: "Слушать")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(inPlayer || recent ? String(localized: "Недавно слушали") : String(localized: "Из медиатеки"), systemImage: "opticaldisc")
                .textCase(.uppercase).font(Theme.listeningMono(.caption2)).fontDesign(nil).tracking(1.1)
                .allowsHitTesting(false)
            Spacer(minLength: 20)
            Text(album.name).font(Theme.listeningDisplay(album.name.count > 16 ? 40 : 54)).fontDesign(nil)
                .tracking(-3).lineSpacing(-4).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).allowsHitTesting(false)
            Text([album.artist, String(localized: "Альбом"), album.year.map(String.init)].compactMap { $0 }.joined(separator: "   ·   "))
                .font(.subheadline).lineLimit(2).allowsHitTesting(false)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions }
                VStack(alignment: .leading, spacing: 4) { actions }
            }.padding(.top, 5)
        }
        .padding(20).frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .foregroundStyle(.white)
        .background {
            NavigationLink(value: album) {
                ZStack {
                    Color(red: 0.06, green: 0.09, blue: 0.14)
                    SleeveImage(id: album.coverArt)
                    LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.14), Color(red: 0.025, green: 0.04, blue: 0.08).opacity(0.88)], startPoint: .top, endPoint: .bottom)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(String(localized: "Открыть альбом"))
                .accessibilityValue(album.name).accessibilityIdentifier("home.artwork")
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius(10)))
        .overlay { RoundedRectangle(cornerRadius: Theme.radius(10)).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
    }

    @ViewBuilder private var actions: some View {
        Button {
            if inPlayer { player.toggle(); return }
            guard !loading else { return }
            loading = true
            Task {
                defer { loading = false }
                let client = library.client
                do {
                    let songs: [Song]
                    if library.isDemo { songs = DemoLibrary.songs(for: album) }
                    else if let client, !library.isOffline {
                        songs = try await client.songs(albumID: album.id)
                        guard client.credentials.account == library.client?.credentials.account else { return }
                        library.cacheSongs(songs, albumID: album.id)
                    } else { songs = library.albumSongs[album.id] ?? [] }
                    if songs.isEmpty { player.show(String(localized: "Нет доступных треков")); return }
                    player.play(songs, shuffle: false, client: client)
                } catch { player.show(LibraryStore.message(error)) }
            }
        } label: {
            HStack(spacing: 7) {
                if loading { ProgressView().controlSize(.small) }
                else { Image(systemName: inPlayer && player.isPlaying ? "pause.fill" : "play.fill") }
                Text(title)
            }.font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 44)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius(9))).foregroundStyle(Theme.onAccent)
        }.buttonStyle(.plain).disabled(loading).accessibilityIdentifier("home.listen")
        NavigationLink(value: album) {
            HStack(spacing: 5) { Text(String(localized: "Открыть альбом")); Image(systemName: "arrow.up.right") }
                .font(.footnote.weight(.semibold)).frame(minHeight: 44)
        }.buttonStyle(.plain).accessibilityIdentifier("home.openAlbum")
    }
}

extension HomeView {
    private var visibleSections: [Appearance.HomeSection] {
        var sections = Appearance.shared.visibleHome
        if UserDefaults.standard.stringArray(forKey: "appearance.homeOrder") == nil,
           let index = sections.firstIndex(of: .recentlyAdded) {
            sections.insert(sections.remove(at: index), at: 0)
        }
        guard library.albums.count <= 12 else { return sections }
        var shown = Set<[String]>()
        if sections.contains(.recentlyAdded), !library.albums.isEmpty {
            shown.insert(library.albums.map(\.id))
        }
        return sections.filter { section in
            let albums: [Album]
            switch section {
            case .recentlyPlayed: albums = library.recentlyPlayed
            case .frequent: albums = library.frequent
            case .favoriteAlbums: albums = library.favorites
            case .discover: albums = library.discover
            case .recentlyAdded, .starredSongs: return true
            }
            return !albums.isEmpty && shown.insert(albums.map(\.id)).inserted
        }
    }

    @ViewBuilder func homeSection(_ section: Appearance.HomeSection, carouselWidth: CGFloat) -> some View {
        switch section {
        case .recentlyPlayed: AlbumCarousel(title: section.title, albums: library.recentlyPlayed, width: carouselWidth)
        case .frequent: AlbumCarousel(title: section.title, albums: library.frequent, width: carouselWidth)
        case .favoriteAlbums: AlbumCarousel(title: section.title, albums: library.favorites, width: carouselWidth)
        case .discover: AlbumCarousel(title: section.title, albums: library.discover, width: carouselWidth)
        case .recentlyAdded:
            VStack(alignment: .leading, spacing: 8) {
                AlbumCarousel(title: section.title, albums: Array(library.albums.prefix(12)), width: carouselWidth,
                              browseType: "newest", openLibrary: openLibrary)
                if library.isConnected { LibraryRefreshStatus() }
            }
            if library.newTracksFailed && !library.lastRefreshFailed {
                Text(String(localized: "Не удалось обновить новые треки")).font(.footnote).foregroundStyle(Theme.secondary)
            }
            if !library.newestSongs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(String(localized: "Новые треки")).font(.title2.bold())
                        Spacer()
                        if library.newestSongs.count > 5 {
                            NavigationLink(String(localized: "Все")) {
                                List {
                                    ForEach(Array(library.newestSongs.enumerated()), id: \.element.id) { index, song in
                                        SongRow(song: song) { player.play(library.newestSongs, at: index, client: library.client) }
                                    }
                                }.navigationTitle(String(localized: "Новые треки"))
                            }.accessibilityIdentifier("home.all-new-tracks")
                        }
                    }
                    ForEach(Array(library.newestSongs.prefix(5).enumerated()), id: \.element.id) { index, song in
                        SongRow(song: song) { player.play(library.newestSongs, at: index, client: library.client) }
                    }
                }
            }
        case .starredSongs:
            if !library.visibleStars.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(section.title).font(.title2.bold())
                        Spacer()
                        NavigationLink { StarredSongsView() } label: { Text(String(localized: "Все")).foregroundStyle(Theme.accent) }
                    }
                    let songs = library.visibleStars
                    #if targetEnvironment(macCatalyst)
                    MacSongTable(songs: Array(songs.prefix(5))) { index in player.play(songs, at: index, client: library.client) }
                    #else
                    ForEach(Array(songs.prefix(4).enumerated()), id: \.offset) { index, song in
                        SongRow(song: song) { player.play(songs, at: index, client: library.client) }
                    }
                    #endif
                }
            }
        }
    }
}

struct AlbumCarousel: View {
    let title: String
    let albums: [Album]
    let width: CGFloat
    var browseType: String? = nil
    var openLibrary: (() -> Void)?
    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil).tracking(-1)
                    Spacer()
                    if let openLibrary {
                        Button(action: openLibrary) {
                            HStack(spacing: 5) { Text(String(localized: "Медиатека")); Image(systemName: "arrow.right") }
                                .font(.caption).foregroundStyle(Theme.secondary).frame(minHeight: 44)
                        }.buttonStyle(.plain).accessibilityIdentifier("home.library")
                    } else if let browseType {
                        NavigationLink { AlbumListPage(title: String(localized: "Все альбомы"), type: browseType) } label: {
                            Label(String(localized: "Все альбомы"), systemImage: "chevron.right").font(.subheadline).foregroundStyle(Theme.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(albums) { album in
                            NavigationLink(value: album) {
                                VStack(alignment: .leading, spacing: 6) {
                                    SleeveImage(id: album.coverArt).frame(width: width, height: width / 1.23)
                                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius(7)))
                                    Text(album.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).lineLimit(1)
                                    Text(album.artist ?? String(localized: "Неизвестный исполнитель")).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                                }.frame(width: width, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollClipDisabled()
            }
        }
    }
}

private struct CatalogHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(Theme.listeningDisplay(38)).fontDesign(nil).tracking(-1.8)
            .foregroundStyle(Theme.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct CatalogAlbumGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var columnCount = 2
    @ViewBuilder let content: Content

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 16), count: typeSize.isAccessibilitySize ? 1 : columnCount)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 20) { content }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Int.self) { geometry in
                // Считаем по ширине самой коллекции: боковая панель и очередь уменьшают область на Mac и iPad.
                switch geometry.size.width {
                case ..<260: 1
                case ..<560: 2
                case ..<820: 3
                default: 4
                }
            } action: { columnCount = $0 }
    }
}

private struct CatalogFilter: View {
    let title: String
    var icon: String? = nil
    var count: Int? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon).accessibilityHidden(true) }
                Text(title)
                if let count { Text(count, format: .number).monospacedDigit().foregroundStyle(Theme.secondary) }
            }
            .font(Theme.listeningMono(.footnote, weight: selected ? .semibold : .regular)).fontDesign(nil)
            .foregroundStyle(selected ? Theme.accent : Theme.primary)
            .padding(.horizontal, 10).frame(minHeight: 46)
            .overlay(alignment: .bottom) { if selected { Rectangle().fill(Theme.accent).frame(height: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count.map { String($0) } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LibraryView: View {
    var categoryOverride: Category? = nil
    enum Category: String, CaseIterable {
        case device, downloads = "Загрузки", albums = "Альбомы", artists = "Артисты", playlists = "Плейлисты",
             songs = "Любимое", radio = "Радио", genres = "Жанры"
        /// The phone tab is named after the device it runs on ("На iPad", "На Mac"), the rest are plain keys.
        @MainActor var title: String {
            self == .device ? String(localized: "На \(Device.name)") : String(localized: String.LocalizationValue(rawValue))
        }
        @MainActor var icon: String {
            switch self {
            case .device: Device.icon
            case .downloads: "arrow.down.circle"
            case .albums: "square.stack"
            case .artists: "person.2"
            case .playlists: "music.note.list"
            case .songs: "heart"
            case .radio: "antenna.radiowaves.left.and.right"
            case .genres: "guitars"
            }
        }
    }
    /// Tabs that make sense right now: without a server only the phone's own music.
    private var categories: [Category] {
        if library.client == nil && !library.isDemo { return [.device, .downloads, .songs, .playlists] }
        if library.isOffline { return [.device, .downloads, .albums, .songs, .playlists] }
        return Category.allCases
    }
    private var current: Category {
        let selected = categoryOverride ?? category
        return categories.contains(selected) ? selected : categories[0]
    }
    private var pageTitle: String {
        guard categoryOverride != nil else { return String(localized: "Медиатека") }
        if current == .device { return String(localized: "На компьютере") }
        if current == .songs { return String(localized: "Избранное") }
        return current.title
    }
    @Environment(DownloadStore.self) private var downloads
    /// Track counts on the phone-storage chips, so it's obvious where the music is.
    private func count(for item: Category) -> Int? {
        switch item {
        case .device: LocalLibrary.shared.songs.count
        case .downloads: downloads.items.count + LocalLibrary.shared.webHistory.count
        default: nil
        }
    }
    enum AlbumSort: String, CaseIterable {
        case newest, alphabeticalByName, alphabeticalByArtist, recent, frequent, random
        var title: String {
            switch self {
            case .newest: String(localized: "Недавно добавленные")
            case .alphabeticalByName: String(localized: "По названию")
            case .alphabeticalByArtist: String(localized: "По исполнителю")
            case .recent: String(localized: "Недавно прослушанные")
            case .frequent: String(localized: "Часто прослушиваемые")
            case .random: String(localized: "Случайные")
            }
        }
    }
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @AppStorage("library.category") private var category = Category.albums
    @AppStorage("library.albumSort") private var sort = AlbumSort.newest
    @State private var creatingPlaylist = false
    @State private var playlistName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CatalogHeading(title: pageTitle)
                if categoryOverride == nil && categories.count > 1 {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: 2) {
                                ForEach(categories, id: \.self) { item in
                                    CatalogFilter(title: item.title, icon: item.icon, count: count(for: item),
                                                  selected: current == item) { category = item }
                                        .id(item)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 0.5) }
                        .onAppear { proxy.scrollTo(current, anchor: .center) }
                        .onChange(of: current) { _, selected in proxy.scrollTo(selected, anchor: .center) }
                    }
                }
                if current == .albums { albumControls }
                switch current {
                case .device: DeviceLibraryView()
                case .albums:
                    let availableSort = library.isOffline ? AlbumSort.newest : sort
                    AlbumBrowser(type: availableSort.rawValue).id(availableSort)
                case .artists: artists
                case .playlists: playlists
                case .songs: favoriteSongs
                case .downloads: DownloadsList()
                case .radio: RadioStationsView()
                case .genres: GenresView()
                }
                if let error = library.error, !library.isOffline { Text(error).foregroundStyle(Theme.secondary) }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: 1280, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(pageTitle).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { ListeningWordmark() } }
            .refreshable { await library.refresh(forceNewTracks: true) }
            .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AddMusicMenu() }
                if current == .playlists && !library.isDemo {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { playlistName = ""; creatingPlaylist = true } label: { Image(systemName: "plus") }.accessibilityLabel(String(localized: "Новый плейлист"))
                    }
                }
            }
            .alert(String(localized: "Новый плейлист"), isPresented: $creatingPlaylist) {
                TextField(String(localized: "Название"), text: $playlistName)
                Button(String(localized: "Создать")) {
                    let name = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    Task {
                        do { try await library.createPlaylist(name: name, songs: []); player.show(String(localized: "Плейлист «\(name)» создан")) }
                        catch { player.error = LibraryStore.message(error) }
                    }
                }
                Button(String(localized: "Отмена"), role: .cancel) {}
            }
    }

    private var albumControls: some View {
        HStack(alignment: .center, spacing: 12) {
            if library.isOffline {
                Text(AlbumSort.newest.title).font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                Menu {
                    Picker(String(localized: "Сортировка"), selection: $sort) {
                        ForEach(AlbumSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.arrow.down").foregroundStyle(Theme.accent)
                        Text(sort.title)
                        Image(systemName: "chevron.down").font(.footnote)
                    }
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Сортировка альбомов"))
                .accessibilityValue(sort.title)
                .accessibilityIdentifier("library.sort")
            }
            Spacer(minLength: 0)
            Button {
                Appearance.shared.libraryGrid.toggle()
            } label: {
                Image(systemName: Appearance.shared.libraryGrid ? "list.bullet" : "square.grid.2x2")
                    .frame(width: 44, height: 44)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(7)))
            }
            .accessibilityLabel(Appearance.shared.libraryGrid ? String(localized: "Показать списком") : String(localized: "Показать сеткой"))
            .accessibilityIdentifier("library.change-layout")
        }
        .buttonStyle(.plain).foregroundStyle(Theme.primary)
    }

    /// Artists grouped by first letter; digits and symbols go under "#".
    @ViewBuilder private var artists: some View {
        let groups = Dictionary(grouping: library.artists) { artist -> String in
            guard let first = artist.name.first, first.isLetter else { return "#" }
            return String(first).uppercased()
        }
        let letters = groups.keys.sorted { lhs, rhs in lhs == "#" ? false : rhs == "#" ? true : lhs.localizedStandardCompare(rhs) == .orderedAscending }
        LazyVStack(alignment: .leading, spacing: 6, pinnedViews: [.sectionHeaders]) {
            ForEach(letters, id: \.self) { letter in
                Section {
                    ForEach(groups[letter] ?? []) { artist in
                        NavigationLink { ArtistDetailView(artist: artist) } label: {
                            HStack(spacing: 14) {
                                Cover(id: artist.coverArt, size: 56).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(artist.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary)
                                    Text(String(localized: "Альбомов: \(artist.albumCount ?? 0)")).font(.footnote).foregroundStyle(Theme.secondary)
                                }
                                Spacer(); Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                            }.padding(.vertical, 4)
                        }.buttonStyle(.plain)
                    }
                } header: {
                    Text(letter).font(.headline).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).background(Theme.background)
                }
            }
        }
    }

    @ViewBuilder private var playlists: some View {
        if library.visiblePlaylists.isEmpty {
            ContentUnavailableView(String(localized: "Плейлистов пока нет"), systemImage: "music.note.list", description: Text(String(localized: "Создай плейлист кнопкой «+» или через меню трека.")))
        }
        ForEach(library.visiblePlaylists) { playlist in
            NavigationLink { PlaylistDetailView(playlist: playlist) } label: {
                // На iPad середина широкой строки попадает в Spacer, но тоже должна открывать плейлист.
                HStack(spacing: 14) {
                    Cover(id: playlist.coverArt, size: 64)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(playlist.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary)
                        if LocalLibrary.shared.isPlaylist(playlist.id) { Text(String(localized: "На этом устройстве")).font(.footnote).foregroundStyle(Theme.secondary) }
                        Text(String(localized: "Треков: \(playlist.songCount ?? 0)")).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    Spacer(); Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("library.playlist." + playlist.id)
        }
    }

    @ViewBuilder private var favoriteSongs: some View {
        let songs = library.visibleStars
        if songs.isEmpty {
            ContentUnavailableView(String(localized: "Любимых треков нет"), systemImage: "heart", description: Text(String(localized: "Отмечай треки сердцем в плеере или через долгое нажатие.")))
        } else {
            PlayButtons(songs: songs)
            #if targetEnvironment(macCatalyst)
            MacSongTable(songs: songs) { index in player.play(songs, at: index, client: library.client) }
            #else
            LazyVStack(spacing: 12) {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song) { player.play(songs, at: index, client: library.client) }
                }
            }
            #endif
        }
    }
}

struct RadioStationsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var stations: [RadioStation] = []
    @State private var loading = true
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
            else if stations.isEmpty {
                ContentUnavailableView(String(localized: "Радиостанций нет"), systemImage: "antenna.radiowaves.left.and.right",
                                       description: Text(String(localized: "Добавь станции в Navidrome: Настройки → Интернет-радио.")))
            }
            ForEach(stations) { station in
                Button { player.playRadio(station, client: library.client) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.title3).frame(width: 48, height: 48)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(10))).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(station.name).foregroundStyle(Theme.primary)
                            Text(URL(string: station.streamUrl)?.host() ?? "").font(.caption).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        if player.current?.id == "radio-\(station.id)" { Image(systemName: "waveform").foregroundStyle(Theme.accent) }
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .task {
            defer { loading = false }
            stations = (try? await library.client?.radioStations()) ?? []
        }
    }
}

/// Songs available offline; works without a connection.
struct DownloadsList: View {
    @Environment(DownloadStore.self) private var downloads
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    var body: some View {
        let songs = downloads.songs
        let pending = downloads.pendingSongs
        let web = LocalLibrary.shared.webHistory
        let pinned = library.playlists.filter { library.pinnedPlaylists.contains($0.id) }
        if !web.isEmpty {
            Text(String(localized: "По ссылке")).font(.headline)
            ForEach(web, id: \.song.id) { track in
                WebDownloadRow(track: track)
            }
        }
        if !pinned.isEmpty {
            ForEach(pinned) { playlist in
                let tracks = library.playlistSongs[playlist.id] ?? []
                let ready = tracks.filter { downloads.isDownloaded($0) }.count
                NavigationLink { PlaylistDetailView(playlist: playlist) } label: {
                    LabeledContent(playlist.name, value: String(localized: "Готово \(ready) из \(tracks.count)"))
                        .font(.subheadline).frame(minHeight: 44)
                }
            }
        }
        if !pending.isEmpty {
            Text(String(localized: "Готово \(songs.count) из \(songs.count + pending.count)"))
                .font(.headline).accessibilityIdentifier("downloads.ready")
            ForEach(pending) { song in
                HStack {
                    VStack(alignment: .leading) {
                        Text(song.title).font(.body)
                        Text(downloads.transferStatus(song)).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    if downloads.state(of: song) == .failed || downloads.state(of: song) == .waitingForSpace {
                        Button(String(localized: "Повторить")) { Task { await downloads.resumePending(songID: song.id) } }
                    }
                }
            }
        }
        if songs.isEmpty && pending.isEmpty && pinned.isEmpty && web.isEmpty {
            ContentUnavailableView(String(localized: "Загрузок нет"), systemImage: "arrow.down.circle",
                                   description: Text(String(localized: "Долгое нажатие на трек или меню альбома → «Скачать». Скачанное играет без сети.")))
        } else if !songs.isEmpty {
            Text(String(localized: "\(songs.count) треков · \(ByteCountFormatter.string(fromByteCount: Int64(downloads.totalSize), countStyle: .file))"))
                .font(.caption).foregroundStyle(Theme.secondary)
            PlayButtons(songs: songs)
            #if targetEnvironment(macCatalyst)
            MacSongTable(songs: songs) { index in player.play(songs, at: index, client: library.client) }
            #else
            LazyVStack(spacing: 12) {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song) { player.play(songs, at: index, client: library.client) }
                }
            }
            #endif
        }
    }
}

/// "Слушать" + "Перемешать" for any list of songs.
struct PlayButtons: View {
    let songs: [Song]
    var playlistID: String? = nil
    var deviceAlbumID: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    var body: some View {
        // В List автоматический стиль объединяет нажатия кнопок одной строки: вместе
        // со «Слушать» срабатывает «Перемешать». У каждой кнопки должно быть своё действие.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let available = library.isOffline || (library.onDeviceOnly && !NetworkMonitor.shared.isOnline)
            ? songs.filter(player.isPlayable) : songs
        layout {
            Button { player.play(available, shuffle: false, client: library.client, playlistID: playlistID, deviceAlbumID: deviceAlbumID) } label: {
                Label(available.count == songs.count ? String(localized: "Слушать") : String(localized: "Слушать доступные · \(available.count) из \(songs.count)"), systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius(13))).foregroundStyle(Theme.onAccent)
            }
            Button { player.play(available, at: available.indices.randomElement() ?? 0, shuffle: true, client: library.client, playlistID: playlistID, deviceAlbumID: deviceAlbumID) } label: {
                Label(String(localized: "Перемешать"), systemImage: "shuffle")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius(13))).foregroundStyle(Theme.primary)
            }
        }.font(.subheadline.weight(.semibold)).buttonStyle(.plain).disabled(available.isEmpty)
    }
}

private struct LibraryRefreshStatus: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize

    private var status: String {
        if library.isLoading { return String(localized: "Обновление медиатеки…") }
        let checked = library.lastLibraryRefresh?.formatted(date: .abbreviated, time: .shortened)
        if library.isOffline || library.lastRefreshFailed {
            let reason = library.isOffline ? String(localized: "Нет связи с сервером") : String(localized: "Не удалось обновить медиатеку")
            if let checked { return reason + "\n" + String(localized: "Сохранённая версия от \(checked)") }
            let saved = library.albums.isEmpty ? String(localized: "Нет сохранённой медиатеки") : String(localized: "Сохранённая медиатека")
            return reason + "\n" + saved
        }
        if let checked { return String(localized: "Обновлено \(checked)") }
        return library.albums.isEmpty ? String(localized: "Ещё не обновлялось") : String(localized: "Сохранённая медиатека")
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(status).font(.caption).foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("library.refresh.status")
            Button { Task { await library.refresh(forceNewTracks: true) } } label: {
                Label(String(localized: "Обновить"), systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: true, vertical: false).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accent)
            .accessibilityIdentifier("library.refresh.action")
        }
    }
}

struct AlbumBrowser: View {
    let type: String
    var genre: String?
    @Environment(LibraryStore.self) private var library

    var body: some View {
        if type == "newest", library.isConnected {
            VStack(alignment: .leading, spacing: 12) {
                LibraryRefreshStatus()
                // При обновлении состав первой страницы и смещения остальных должны меняться вместе.
                AlbumPages(type: type, firstPage: library.albums)
                    .id(library.lastLibraryRefresh)
            }
            .task { if !library.isOffline { await library.refresh() } }
        } else {
            AlbumPages(type: type, genre: genre)
        }
    }
}

/// Server-side sorted album list that loads the next page when the last row appears.
private struct AlbumPages: View {
    let type: String
    let genre: String?
    private let usesLibrarySnapshot: Bool
    @Environment(LibraryStore.self) private var library
    @State private var albums: [Album]
    @State private var hasMore: Bool
    @State private var loading = false
    @State private var error: String?
    private static let pageSize = 40

    init(type: String, genre: String? = nil, firstPage: [Album]? = nil) {
        self.type = type
        self.genre = genre
        usesLibrarySnapshot = firstPage != nil
        _albums = State(initialValue: firstPage ?? [])
        _hasMore = State(initialValue: firstPage.map { $0.count == Self.pageSize } ?? true)
    }

    var body: some View {
        Group {
            if Appearance.shared.libraryGrid {
                CatalogAlbumGrid {
                    ForEach(albums) { album in
                        NavigationLink(value: album) { AlbumGridTile(album: album) }.buttonStyle(.plain)
                            .onAppear { if album.id == albums.last?.id { Task { await loadMore() } } }
                    }
                }
            } else {
                LazyVStack(spacing: 16) {
                    ForEach(albums) { album in
                        AlbumRow(album: album).onAppear { if album.id == albums.last?.id { Task { await loadMore() } } }
                    }
                }
            }
        }
        LazyVStack(spacing: 16) {
            if loading { ProgressView().padding() }
            if let error {
                Text(error).foregroundStyle(Theme.secondary)
                Button(String(localized: "Повторить")) { Task { await loadMore() } }
            }
            if !loading && error == nil && !hasMore && albums.isEmpty &&
                !(usesLibrarySnapshot && (library.isLoading || library.lastLibraryRefresh == nil || library.lastRefreshFailed || library.isOffline)) {
                ContentUnavailableView(String(localized: "Альбомов нет"), systemImage: "square.stack")
            }
        }
        .task { if !usesLibrarySnapshot && albums.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard hasMore, !loading else { return }
        if usesLibrarySnapshot && library.isOffline { return }
        if library.isDemo {
            let catalog = DemoLibrary.albums
            albums = switch LibraryView.AlbumSort(rawValue: type) {
            case .alphabeticalByName: catalog.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            case .alphabeticalByArtist: catalog.sorted { ($0.artist ?? "").localizedStandardCompare($1.artist ?? "") == .orderedAscending }
            case .recent: library.recentlyPlayed
            case .frequent: library.frequent
            case .random: catalog.shuffled()
            default: catalog
            }
            hasMore = false
            return
        }
        guard let client = library.client else { hasMore = false; return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let page = try await client.albums(type: type, offset: albums.count, size: Self.pageSize, genre: genre)
            let known = Set(albums.map(\.id))
            albums += page.filter { !known.contains($0.id) }
            // "random" returns a new sample on every call, so paging it would never end.
            hasMore = page.count == Self.pageSize && type != "random"
        } catch { self.error = LibraryStore.message(error) }
    }
}

struct AlbumListPage: View {
    let title: String
    let type: String
    var genre: String?
    var body: some View {
        ScrollView { AlbumBrowser(type: type, genre: genre).padding(24) }
            .background(Theme.background).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

struct GenresView: View {
    @Environment(LibraryStore.self) private var library
    @State private var genres: [Genre] = []
    @State private var loading = true
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
            else if genres.isEmpty { ContentUnavailableView(String(localized: "Жанров нет"), systemImage: "guitars", description: Text(String(localized: "Жанры берутся из тегов файлов."))) }
            ForEach(genres) { genre in
                NavigationLink { AlbumListPage(title: genre.value, type: "byGenre", genre: genre.value) } label: {
                    HStack {
                        Text(genre.value).foregroundStyle(Theme.primary)
                        Spacer()
                        Text("\(genre.albumCount ?? 0)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondary)
                    }.padding(.vertical, 12)
                }.buttonStyle(.plain)
                Divider().overlay(Theme.surface)
            }
        }
        .task {
            defer { loading = false }
            genres = (try? await library.client?.genres()) ?? []
        }
    }
}

struct StarredSongsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    var body: some View {
        let songs = library.visibleStars
        ScrollView {
            VStack(spacing: 18) {
                PlayButtons(songs: songs)
                #if targetEnvironment(macCatalyst)
                MacSongTable(songs: songs) { index in player.play(songs, at: index, client: library.client) }
                #else
                LazyVStack(spacing: 12) {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song) { player.play(songs, at: index, client: library.client) }
                    }
                }
                #endif
            }.padding(24)
        }.background(Theme.background).navigationTitle(String(localized: "Любимые треки")).navigationBarTitleDisplayMode(.inline)
    }
}

/// Grid cell that sizes its cover to the column width.
struct AlbumGridTile: View {
    let album: Album
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { GeometryReader { proxy in Cover(id: album.coverArt, size: proxy.size.width) } }
            Text(album.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary).lineLimit(3)
            Text(album.artist ?? String(localized: "Неизвестный исполнитель")).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
        }.contentShape(Rectangle())
    }
}

struct AlbumRow: View {
    let album: Album
    var body: some View {
        NavigationLink(value: album) {
            HStack(spacing: 14) {
                Cover(id: album.coverArt, size: 70)
                VStack(alignment: .leading, spacing: 5) {
                    Text(album.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary).lineLimit(3)
                    Text(album.artist ?? String(localized: "Неизвестный исполнитель")).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                    Text([album.year.map(String.init), album.songCount.map { String(localized: "Треков: \($0)") }].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

@MainActor private func collectionSleeveWidth(_ width: CGFloat, typeSize: DynamicTypeSize) -> CGFloat? {
    guard UIDevice.current.userInterfaceIdiom != .phone, width >= 730, !typeSize.isAccessibilitySize else { return nil }
    return min(320, max(236, width * 0.30))
}

struct AlbumDetailView: View {
    let album: Album
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var highlighted: String?
    @State private var addedCount = 0
    @State private var stale = false
    @State private var checkRequest = UUID()
    @State private var error: String?
    @State private var starred = false
    @State private var saving = false
    @State private var addToPlaylist = false
    @State private var notes: String?
    @State private var notesExpanded = false
    @FocusState private var filterFocused: Bool
    @State private var query = ""
    @State private var order = SongOrder.original
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var addSelection = false
    @State private var reveal = 0
    @State private var showingListOptions = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        let visible = order.apply(songs, query: query, durationOf: DownloadStore.shared.displayDuration)
        let chosen = visible.filter { selected.contains($0.id) }
        GeometryReader { geometry in
            let sleeve = collectionSleeveWidth(geometry.size.width, typeSize: typeSize)
            ScrollViewReader { proxy in
                ScrollView {
                    let layout = sleeve == nil ? AnyLayout(VStackLayout(spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 28))
                    layout {
                        albumHeader(songs: visible, sleeve: sleeve).frame(width: sleeve)
                        VStack(spacing: 18) {
                            trackList(visible, chosen: chosen, proxy: proxy)
                        }.frame(maxWidth: .infinity)
                    }.padding(sizeClass == .regular ? 24 : 18)
                }
                .task(id: reveal) {
                    guard reveal > 0, let id = player.current?.id else { return }
                    await Task.yield()
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }.background(Theme.background).navigationTitle(String(localized: "Альбом")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                #if !targetEnvironment(macCatalyst)
                if UIDevice.current.userInterfaceIdiom == .phone {
                    ToolbarItem(placement: .principal) { ListeningWordmark() }
                }
                #endif
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        guard let client = library.client else { player.error = MusicError.demo.localizedDescription; return }
                        saving = true
                        Task {
                            do {
                                _ = try await client.request(starred ? "unstar" : "star", parameters: ["albumId": album.id])
                                starred.toggle(); await library.refresh()
                            } catch { self.error = LibraryStore.message(error) }
                            saving = false
                        }
                    } label: { Image(systemName: starred ? "heart.fill" : "heart") }
                        .disabled(saving).accessibilityLabel(starred ? String(localized: "Убрать из избранного") : String(localized: "В избранное"))
                    Menu {
                        Button(String(localized: "Проверить обновления"), systemImage: "arrow.clockwise") { Task { await load() } }
                            .disabled(loading)
                        SongActions(songs: songs, addToPlaylist: $addToPlaylist)
                    } label: { Image(systemName: "ellipsis") }
                        .disabled(library.client == nil).accessibilityLabel(String(localized: "Действия с альбомом"))
                }
            }
            .sheet(isPresented: $addToPlaylist) { PlaylistPicker(songs: songs) }
            .sheet(isPresented: $addSelection) { PlaylistPicker(songs: chosen) }
            .task { starred = album.starred != nil; await load() }
    }
    @ViewBuilder private func trackList(_ visible: [Song], chosen: [Song], proxy: ScrollViewProxy) -> some View {
        if let notes, !notes.isEmpty {
            Text(notes).font(.callout).foregroundStyle(Theme.secondary).lineLimit(notesExpanded ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture { withAnimation { notesExpanded.toggle() } }
                .accessibilityHint(notesExpanded ? String(localized: "Свернуть описание") : String(localized: "Показать описание полностью"))
        }
        if !library.isDemo, let checked = library.albumChecked[album.id] {
            HStack {
                let time = checked.formatted(date: .abbreviated, time: .shortened)
                Text(stale ? String(localized: "Сохранённая версия от \(time)") : String(localized: "Состав проверен \(time)"))
                if let highlighted, addedCount > 0 {
                    Button(String(localized: "Новые треки: \(addedCount)")) {
                        query = ""
                        Task { @MainActor in await Task.yield(); withAnimation { proxy.scrollTo(highlighted, anchor: .center) } }
                    }
                }
            }.font(.caption).foregroundStyle(Theme.secondary)
        } else if stale {
            Text(String(localized: "Сохранённый треклист")).font(.caption).foregroundStyle(Theme.secondary)
        }
        if loading { ProgressView() }
        if let error {
            Text(error).foregroundStyle(Theme.secondary)
            Button(String(localized: "Повторить")) { Task { await load() } }
        }
        HStack(spacing: 8) {
            Text(String(localized: "Треки")).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil)
            Spacer()
            Text([String(localized: "Треков: \(visible.count)"), timeLabel(visible.reduce(0) { $0 + (DownloadStore.shared.displayDuration($1) ?? 0) })].joined(separator: " · "))
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary).accessibilityIdentifier("album.summary")
            Button {
                showingListOptions.toggle()
            } label: {
                Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44)
                    .foregroundStyle(showingListOptions || !query.isEmpty || order != .original ? Theme.accent : Theme.secondary)
            }.buttonStyle(.plain).accessibilityLabel(String(localized: "Настроить список")).accessibilityIdentifier("album.options")
        }
        if showingListOptions {
            VStack(spacing: 12) {
                TextField(String(localized: "Поиск в списке"), text: $query).textFieldStyle(.roundedBorder).accessibilityIdentifier("album.filter").focused($filterFocused).submitLabel(.done).onSubmit { filterFocused = false }
                HStack {
                    Picker(String(localized: "Порядок треков"), selection: $order) {
                        ForEach(SongOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu)
                    Spacer()
                    Button(String(localized: "Текущий трек")) { query = ""; reveal += 1 }
                        .disabled(!songs.contains { $0.id == player.current?.id })
                }
                HStack {
                    Spacer()
                    Button(selecting ? String(localized: "Готово") : String(localized: "Выбрать")) { selecting.toggle(); selected = [] }
                }
                if selecting {
                    HStack {
                        Button(String(localized: "Выбрать все")) { selected = Set(visible.map(\.id)) }
                        Menu {
                            SongActions(songs: chosen, addToPlaylist: $addSelection)
                        } label: { Text(String(localized: "Выбрано: \(chosen.count)")) }.disabled(chosen.isEmpty)
                        Spacer()
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }
        #if targetEnvironment(macCatalyst)
        MacSongTable(songs: visible, showsAlbum: false, selection: selecting ? $selected : nil) { index in player.play(visible, at: index, client: library.client) }
        #else
        LazyVStack(spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.offset) { index, song in
                HStack {
                    if selecting {
                        Button {
                            if selected.contains(song.id) { selected.remove(song.id) } else { selected.insert(song.id) }
                        } label: { Image(systemName: selected.contains(song.id) ? "checkmark.circle.fill" : "circle").frame(width: 36, height: 44) }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent)
                            .accessibilityLabel(String(localized: "Выбрать") + " " + song.title)
                            .accessibilityIdentifier("album.selection." + song.id)
                    }
                    SongRow(song: song, number: index + 1) { player.play(visible, at: index, client: library.client) }
                    if sizeClass == .compact {
                        Button { player.addToQueue([song], client: library.client) } label: {
                            Image(systemName: "text.badge.plus").foregroundStyle(Theme.accent).frame(width: 44, height: 44)
                        }.buttonStyle(.plain).accessibilityLabel(String(localized: "В конец очереди") + ", " + song.title)
                    } else if library.client != nil { SongFavoriteButton(song: song) }
                }.id(song.id)
                Rectangle().fill(Theme.divider).frame(height: 0.5).accessibilityHidden(true)
            }
        }.id(selecting)
        #endif
    }

    @ViewBuilder private func albumHeader(songs: [Song], sleeve: CGFloat?) -> some View {
        let available = library.isOffline ? songs.filter(player.isPlayable) : songs
        if let sleeve {
            VStack(alignment: .leading, spacing: 16) {
                Cover(id: album.coverArt, size: sleeve)
                albumTitle
                PlayButtons(songs: songs)
            }
        } else if sizeClass == .regular {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 24) {
                    Cover(id: album.coverArt, size: 200)
                    VStack(alignment: .leading, spacing: 12) {
                        albumTitle
                        PlayButtons(songs: songs).frame(minWidth: 275, maxWidth: 380)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        Cover(id: album.coverArt, size: 120)
                        albumTitle
                    }
                    PlayButtons(songs: songs).frame(maxWidth: 380)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                Color.clear.aspectRatio(1.48, contentMode: .fit)
                    .overlay { SleeveImage(id: album.coverArt) }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius(8))).padding(.bottom, 4)
                Label([String(localized: "Альбом").uppercased(), album.year.map(String.init)].compactMap { $0 }.joined(separator: "  /  "), systemImage: "opticaldisc")
                    .font(Theme.listeningMono(.caption2)).fontDesign(nil).tracking(1).foregroundStyle(Theme.secondary)
                Text(album.name).font(Theme.listeningDisplay(38)).fontDesign(nil).tracking(-1.8).foregroundStyle(Theme.primary).accessibilityAddTraits(.isHeader)
                Text(album.artist ?? String(localized: "Неизвестный исполнитель")).font(.body).foregroundStyle(Theme.secondary)
                HStack(spacing: 9) {
                    Button { player.play(available, shuffle: false, client: library.client) } label: {
                        Label(available.count == songs.count ? String(localized: "Слушать") : String(localized: "Слушать доступные · \(available.count) из \(songs.count)"), systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 20).frame(minHeight: 44)
                            .foregroundStyle(Theme.onAccent).background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius(9)))
                    }
                    Button { player.play(available, at: available.indices.randomElement() ?? 0, shuffle: true, client: library.client) } label: {
                        Image(systemName: "shuffle").frame(width: 44, height: 44)
                            .overlay { Circle().strokeBorder(Theme.divider) }
                    }.accessibilityLabel(String(localized: "Перемешать"))
                    if library.client != nil || library.isDemo {
                        Button { DownloadStore.shared.download(songs) } label: {
                            Image(systemName: library.isDemo ? "checkmark" : "arrow.down.to.line").frame(width: 44, height: 44)
                                .overlay { Circle().strokeBorder(Theme.divider) }
                        }.accessibilityLabel(library.isDemo ? String(localized: "На устройстве") : String(localized: "Скачать альбом")).disabled(library.isDemo || library.isOffline)
                    }
                }.foregroundStyle(Theme.primary).buttonStyle(.plain).disabled(available.isEmpty).padding(.top, 4)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var albumTitle: some View {
        VStack(alignment: sizeClass == .regular ? .leading : .center, spacing: 4) {
            Text(album.name).font(UIDevice.current.userInterfaceIdiom == .phone ? .title.bold() : Theme.listeningMono(.title, weight: .semibold)).fontDesign(UIDevice.current.userInterfaceIdiom == .phone && Appearance.shared.roundedFont ? .rounded : nil).foregroundStyle(Theme.primary)
            Text([album.artist ?? String(localized: "Неизвестный исполнитель"), album.year.map(String.init)]
                .compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.secondary)
        }
    }

    private func load() async {
        let request = UUID()
        checkRequest = request
        loading = true; error = nil; addedCount = 0; highlighted = nil
        defer { if checkRequest == request { loading = false } }
        if library.isDemo { songs = DemoLibrary.songs(for: album); return }
        let prior = library.albumSongs[album.id]
        if let prior { songs = prior }
        stale = prior != nil
        guard NetworkMonitor.shared.isOnline, let client = library.client else {
            if prior == nil { error = String(localized: "Альбом не открывался раньше — треклист появится, когда будет связь с сервером.") }
            return
        }
        do {
            let fresh = try await client.songs(albumID: album.id)
            guard !Task.isCancelled, checkRequest == request, client.credentials.account == library.client?.credentials.account else { return }
            if let prior {
                var seen = Set(prior.map(\.id))
                let added = fresh.filter { seen.insert($0.id).inserted }
                highlighted = added.first?.id; addedCount = added.count
            }
            songs = fresh; stale = false
            library.cacheSongs(songs, albumID: album.id)
        } catch {
            guard !Task.isCancelled, checkRequest == request else { return }
            self.error = LibraryStore.message(error)
            return
        }
        if notes == nil, let info = try? await client.albumInfo(id: album.id), checkRequest == request { notes = info.notes.map(stripHTML) }
    }
}

/// Last.fm texts come with HTML links and entities; show them as plain text.
func stripHTML(_ text: String) -> String {
    text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&#39;", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
}

struct ArtistDetailView: View {
    let artist: Artist
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var albums: [Album] = []
    @State private var topSongs: [Song] = []
    @State private var biography: String?
    @State private var imageURL: URL?
    @State private var bioExpanded = false
    @State private var error: String?
    @State private var loading = true
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(spacing: 12) {
                    Group {
                        if let imageURL {
                            AsyncImage(url: imageURL) { image in image.resizable().scaledToFill() } placeholder: { Cover(id: artist.coverArt, size: 180) }
                        } else { Cover(id: artist.coverArt, size: 180) }
                    }.frame(width: 180, height: 180).clipShape(Circle())
                    Text(artist.name).font(.title.bold()).multilineTextAlignment(.center)
                    Text(String(localized: "Альбомов: \(albums.isEmpty ? artist.albumCount ?? 0 : albums.count)")).font(.caption).foregroundStyle(Theme.secondary)
                }.frame(maxWidth: .infinity)
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if let error { Text(error).foregroundStyle(Theme.secondary) }
                if let biography, !biography.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Об исполнителе")).font(.title2.bold())
                        Text(biography).font(.callout).foregroundStyle(Theme.secondary).lineLimit(bioExpanded ? nil : 4)
                        Button(bioExpanded ? String(localized: "Свернуть") : String(localized: "Читать полностью")) { withAnimation { bioExpanded.toggle() } }.font(.callout)
                    }
                }
                if !topSongs.isEmpty {
                    Text(String(localized: "Популярные треки")).font(.title2.bold())
                    PlayButtons(songs: topSongs)
                    ForEach(Array(topSongs.prefix(5).enumerated()), id: \.offset) { index, song in
                        SongRow(song: song) { player.play(topSongs, at: index, client: library.client) }
                    }
                }
                if !albums.isEmpty {
                    Text(String(localized: "Альбомы")).font(.title2.bold())
                    LazyVStack(spacing: 16) { ForEach(albums) { AlbumRow(album: $0) } }
                }
            }.padding(24)
        }.background(Theme.background).navigationBarTitleDisplayMode(.inline)
            .task {
                defer { loading = false }
                if library.isDemo { albums = library.albums.filter { $0.artist == artist.name }; return }
                guard let client = library.client else { return }
                // Top songs need Last.fm on the server; without it the section simply stays hidden.
                async let top = try? client.topSongs(artist: artist.name)
                async let info = try? client.artistInfo(id: artist.id)
                do { albums = try await client.request("getArtist", parameters: ["id": artist.id]).artist?.album ?? [] }
                catch { self.error = LibraryStore.message(error) }
                topSongs = await top ?? []
                if let details = await info ?? nil {
                    biography = details.biography.map(stripHTML)
                    // Only HTTPS images; Last.fm placeholders are skipped by Navidrome when there is no photo.
                    imageURL = details.largeImageUrl.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
                }
            }
    }
}

struct PlaylistDetailView: View {
    let playlist: MusicPlaylist
    var focusedTrack: PlaybackQueue.PlaylistTrack? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(DownloadStore.self) private var downloads
    private var songs: [Song] { library.songs(in: playlist.id) ?? [] }
    private var onDevice: Bool { LocalLibrary.shared.isPlaylist(playlist.id) }
    @State private var cachedOnly = false
    private var offline: Bool { !onDevice && (library.isOffline || cachedOnly) }
    private func canPlay(_ song: Song) -> Bool {
        LocalLibrary.isLocal(song.id) || !(offline || library.isOffline) || downloads.isDownloaded(song)
    }
    private var playable: [Song] { songs.filter(canPlay) }
    private var pinned: Bool { library.pinnedPlaylists.contains(playlist.id) }
    @State private var error: String?
    @State private var loading = true
    @State private var confirmDelete = false
    @State private var exportTask: Task<Void, Never>?
    @State private var exportURL: URL?
    @State private var showingExport = false
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let focusRow = focusedTrack?.row(in: songs)
        ScrollViewReader { proxy in
            GeometryReader { geometry in
                let sleeve = collectionSleeveWidth(geometry.size.width, typeSize: typeSize)
                trackList(sleeve: sleeve, width: geometry.size.width)
            }.task(id: focusRow) {
                guard let focusRow else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(focusRow, anchor: .center)
            }
        }
        .background(Theme.background)
        .navigationTitle(playlist.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if onDevice && LocalLibrary.shared.canExportPlaylist(playlist.id) {
                        Button(String(localized: "Экспортировать с файлами"), systemImage: "square.and.arrow.up") {
                            exportTask = Task {
                                defer { exportTask = nil }
                                do {
                                    let url = try await LocalLibrary.shared.exportPlaylist(playlist.id)
                                    guard !Task.isCancelled else {
                                        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                                        return
                                    }
                                    exportURL = url
                                    showingExport = true
                                } catch { if !Task.isCancelled { player.error = error.localizedDescription } }
                            }
                        }.disabled(exportTask != nil || songs.isEmpty).accessibilityIdentifier("playlist.export")
                    }
                    Button(String(localized: "Удалить плейлист"), systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis") }.disabled(!onDevice && (library.client == nil || offline))
                    .accessibilityLabel(String(localized: "Ещё")).accessibilityIdentifier("playlist.options")
            }
        }
        .onDisappear { exportTask?.cancel() }
        .sheet(isPresented: $showingExport, onDismiss: {
            if let exportURL { try? FileManager.default.removeItem(at: exportURL.deletingLastPathComponent()) }
            exportURL = nil
        }) {
            if let exportURL { PlaylistExportPicker(source: exportURL) { showingExport = false } }
        }
        .confirmationDialog(String(localized: "Удалить «\(playlist.name)»?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(String(localized: "Удалить"), role: .destructive) {
                Task {
                    do {
                        if onDevice { try LocalLibrary.shared.deletePlaylist(playlist.id) }
                        else { _ = try await library.client?.request("deletePlaylist", parameters: ["id": playlist.id]); await library.reloadPlaylists() }
                        dismiss()
                    } catch { self.error = LibraryStore.message(error) }
                }
            }
        } message: { Text(String(localized: "Треки останутся в медиатеке.")) }
        .task(id: playlist.id) {
            await load()
            if let focusedTrack, !Task.isCancelled, error == nil, !cachedOnly, focusedTrack.row(in: songs) == nil {
                player.show(String(localized: "Трека больше нет в этом плейлисте"))
            }
        }
        .refreshable { await load() }
    }

    private func playlistHeader(cover: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Cover(id: playlist.coverArt, size: cover).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text(playlist.name).font(Theme.listeningMono(.title2, weight: .semibold)).fontDesign(nil)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(String(localized: "Треков: \(songs.count)"))
                    .font(Theme.listeningMono(.caption)).fontDesign(nil).foregroundStyle(Theme.secondary)
            }
            PlayButtons(songs: playable, playlistID: playlist.id)
            if exportTask != nil { ProgressView(String(localized: "Подготовка плейлиста…")) }
            pinControls.frame(maxWidth: .infinity)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func trackList(sleeve: CGFloat?, width: CGFloat) -> some View {
        #if targetEnvironment(macCatalyst)
        ScrollView {
            let layout = sleeve == nil ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24)) : AnyLayout(HStackLayout(alignment: .top, spacing: 28))
            layout {
                playlistHeader(cover: sleeve ?? 180).frame(maxWidth: sleeve ?? 380)
                VStack(alignment: .leading, spacing: 12) {
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    if let error { Text(error).foregroundStyle(Theme.secondary) }
                    MacSongTable(songs: songs, showsAlbum: width - (sleeve ?? 0) >= 690,
                                 remove: offline ? nil : { index in remove(IndexSet(integer: index)) }, playlistID: playlist.id) { index in play(at: index) }
                }
            }.padding(24)
        }
        #else
        HStack(alignment: .top, spacing: 0) {
            if let sleeve {
                ScrollView { playlistHeader(cover: sleeve).padding(20) }.frame(width: sleeve + 40)
            }
            let sourceTrack = player.queue.current?.playlistTrack
            let isSource = sourceTrack?.playlistID == playlist.id
            let currentRow = isSource ? sourceTrack?.row(in: songs) : nil
            List {
                if sleeve == nil {
                    Section { playlistHeader(cover: 180).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                }
                if loading { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                if let error { Text(error).foregroundStyle(Theme.secondary).listRowBackground(Color.clear) }
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song, isCurrent: isSource ? currentRow == index : nil, titleLineLimit: 2) { play(at: index) }
                        .disabled(!canPlay(song))
                        .deleteDisabled(offline)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .accessibilityIdentifier("playlist.track.\(index)")
                        .id(index)
                }
                .onDelete { offsets in remove(offsets) }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
        }
        #endif
    }

    @ViewBuilder private var pinControls: some View {
        if !onDevice, library.client != nil, library.playlistSongs[playlist.id] != nil {
            VStack(spacing: 5) {
                Button {
                    library.setPlaylistPinned(playlist.id, pinned: !pinned)
                } label: {
                    Label(pinned ? String(localized: "Снять закрепление") : String(localized: "Хранить на устройстве"),
                          systemImage: pinned ? "pin.slash" : "pin")
                }.buttonStyle(.bordered).accessibilityIdentifier("playlist.pin")
                if cachedOnly && !library.isOffline {
                    HStack {
                        Text(String(localized: "Сохранённый треклист"))
                        Button(String(localized: "Повторить")) { Task { await load() } }
                    }.font(.caption)
                }
                if pinned || offline {
                    let ready = songs.filter { downloads.isDownloaded($0) }.count
                    Text(String(localized: "Готово \(ready) из \(songs.count)")).font(.caption)
                        .foregroundStyle(Theme.secondary).accessibilityIdentifier("playlist.ready")
                    if pinned && ready < songs.count {
                        if offline { Text(String(localized: "Ожидает подключения")).font(.caption) }
                        else if UserDefaults.standard.bool(forKey: DownloadStore.wifiOnlyKey), NetworkMonitor.shared.isExpensive {
                            Text(String(localized: "Ожидает Wi-Fi")).font(.caption)
                        } else {
                            let waiting = songs.contains { downloads.active[$0.id] == .waitingForSpace }
                            if waiting { Text(String(localized: "Ожидает свободного места")).font(.caption) }
                            if waiting || songs.contains(where: { downloads.active[$0.id] == .failed }) {
                                Button(String(localized: "Повторить загрузку")) {
                                    downloads.download(songs.filter {
                                        downloads.active[$0.id] == .failed || downloads.active[$0.id] == .waitingForSpace
                                    }, forPlaylist: true)
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
    }

    private func play(at index: Int) {
        guard songs.indices.contains(index) else { return }
        if offline || library.isOffline {
            guard canPlay(songs[index]) else { return }
            let position = songs.prefix(index).filter(canPlay).count
            player.play(playable, at: position, client: library.client, playlistID: playlist.id)
        } else { player.play(songs, at: index, client: library.client, playlistID: playlist.id) }
    }

    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        if onDevice { cachedOnly = false; return }
        guard NetworkMonitor.shared.isOnline else {
            cachedOnly = true
            if library.playlistSongs[playlist.id] == nil { error = MusicError.offline.localizedDescription }
            return
        }
        do {
            try await library.fetchPlaylist(playlist.id)
            cachedOnly = false
        } catch is CancellationError { }
        catch {
            cachedOnly = true
            if library.playlistSongs[playlist.id] == nil { self.error = LibraryStore.message(error) }
        }
    }

    private func remove(_ offsets: IndexSet) {
        if onDevice {
            do { try LocalLibrary.shared.removeEntries(offsets, in: playlist.id) } catch { self.error = LibraryStore.message(error) }
            return
        }
        guard let client = library.client, !offline else { return }
        Task {
            do {
                try await client.removeFromPlaylist(id: playlist.id, indexes: Array(offsets))
                await load()
                await library.reloadPlaylists()
            } catch {
                self.error = LibraryStore.message(error)
                await load()
            }
        }
    }
}

/// Поле остаётся первым ответчиком, когда SwiftUI заменяет историю результатами запроса.
struct CatalogSearchField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var prompt = String(localized: "Трек, альбом, артист или плейлист")
    var identifier = "search.field"
    let submit: (String) -> Void

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var owner: CatalogSearchField
        init(_ owner: CatalogSearchField) { self.owner = owner }

        @objc func changed(_ field: UITextField) { owner.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ textField: UITextField) { owner.focused = true }
        func textFieldDidEndEditing(_ textField: UITextField) { owner.focused = false }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            owner.submit(textField.text ?? "")
            textField.resignFirstResponder()
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISearchTextField {
        let field = UISearchTextField(frame: .zero)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.placeholder = prompt
        field.accessibilityLabel = field.placeholder
        field.accessibilityIdentifier = identifier
        field.accessibilityTraits.insert(.searchField)
        field.adjustsFontForContentSizeCategory = true
        field.font = .preferredFont(forTextStyle: .body)
        field.returnKeyType = .search
        field.clearButtonMode = .whileEditing
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UISearchTextField, context: Context) {
        context.coordinator.owner = self
        if !focused, field.isFirstResponder { field.resignFirstResponder() }
        if field.text != text && field.markedTextRange == nil { field.text = text }
        field.backgroundColor = UIColor(Theme.surface)
        field.textColor = UIColor(Theme.primary)
        field.tintColor = UIColor(Theme.accent)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISearchTextField, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: max(48, (uiView.font?.lineHeight ?? 22) + 20))
    }
}

struct SearchView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @State private var query = ""
    @State private var searchFocused = false
    @State private var result = SearchResult()
    @State private var loading = false
    @State private var error: String?
    @State private var filter = Filter.all
    @AppStorage("search.history") private var historyData = Data()
    enum Filter: String, CaseIterable { case all = "Всё", artists = "Исполнители", albums = "Альбомы", songs = "Треки", playlists = "Плейлисты" }

    private struct Request: Equatable {
        let query: String
        let account: String?
        let offline: Bool
        let demo: Bool
        let retry: Int
    }
    @State private var retry = 0
    private var request: Request {
        Request(query: query, account: library.client?.credentials.account, offline: library.isOffline, demo: library.isDemo, retry: retry)
    }

    private var history: [String] { (try? JSONDecoder().decode([String].self, from: historyData)) ?? [] }
    private func remember(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let list = [trimmed] + history.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        historyData = (try? JSONEncoder().encode(Array(list.prefix(12)))) ?? Data()
    }
    private func show(_ kind: Filter) -> Bool { filter == .all || filter == kind }

    private var deviceSongs: [Song] {
        var seen = Set<String>()
        return (LocalLibrary.shared.songs + downloads.songs).filter { seen.insert($0.id).inserted }
    }

    private var emptyQuery: Bool { query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @State private var morePage: SearchCursor?
    @State private var loadingNext = false
    private var matchedPlaylists: [MusicPlaylist] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.visiblePlaylists.filter { $0.name.localizedCaseInsensitiveContains(term) &&
            (!library.isOffline || LocalLibrary.shared.isPlaylist($0.id) || library.pinnedPlaylists.contains($0.id)) }
    }

    private var matchedDeviceAlbums: [DeviceAlbum] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return LocalLibrary.shared.albums.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    private func nextPage() async {
        guard let client = library.client, let page = morePage, !loadingNext else { return }
        let key = request
        loadingNext = true
        do {
            let more = try await client.search(key.query.trimmingCharacters(in: .whitespacesAndNewlines), after: page)
            guard request == key, morePage == page else { return }
            var cursor = page
            result.append(more)
            morePage = cursor.advance(after: more) ? cursor : nil
            error = nil
        } catch { if request == key { self.error = LibraryStore.message(error) } }
        if request == key { loadingNext = false }
    }

    private func count(_ scope: Filter) -> Int {
        switch scope {
        case .all: count(.artists) + count(.albums) + count(.songs) + count(.playlists)
        case .playlists: matchedPlaylists.count
        case .artists: result.artist?.count ?? 0
        case .albums: (result.album?.count ?? 0) + matchedDeviceAlbums.count
        case .songs: result.song?.count ?? 0
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil)
            .tracking(-0.7).foregroundStyle(Theme.primary).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var discovery: some View {
        if !history.isEmpty {
            HStack {
                sectionHeading(String(localized: "Недавние запросы"))
                Spacer()
                Button(String(localized: "Очистить")) { historyData = Data() }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            }
            VStack(spacing: 0) {
                ForEach(history, id: \.self) { item in
                    Button { query = item } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.secondary)
                            Text(item).foregroundStyle(Theme.primary)
                            Spacer()
                            Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(Theme.secondary)
                        }.padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if item != history.last { Divider().overlay(Theme.divider) }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(9)))
        }
        let recent = library.recentlyPlayed
        let suggestions = recent.isEmpty ? library.albums : recent
        if !suggestions.isEmpty {
            sectionHeading(recent.isEmpty ? String(localized: "Недавно добавлено") : String(localized: "Недавно слушали"))
            CatalogAlbumGrid {
                ForEach(suggestions.prefix(6)) { album in
                    NavigationLink(value: album) { AlbumGridTile(album: album) }
                        .buttonStyle(.plain)
                }
            }
        } else if !deviceSongs.isEmpty {
            sectionHeading(String(localized: "На \(Device.name)"))
            let songs = Array(deviceSongs.prefix(5))
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                SongRow(song: song) { player.play(songs, at: index, client: library.client) }
            }
        } else if history.isEmpty {
            ContentUnavailableView(String(localized: "Найди своё звучание"), systemImage: "magnifyingglass",
                                   description: Text(String(localized: "Ищи треки, альбомы, артистов и плейлисты.")))
        }
    }

    private func playSearchResult(_ songs: [Song], at index: Int) {
        #if !targetEnvironment(macCatalyst)
        searchFocused = false
        #endif
        player.play(songs, at: index, client: library.client)
    }

    @ViewBuilder private var matches: some View {
        if loading { ProgressView().frame(maxWidth: .infinity) }
        if let error {
            HStack {
                Text(error).font(.callout).foregroundStyle(Theme.secondary)
                Button(String(localized: "Повторить")) {
                    if morePage != nil { Task { await nextPage() } } else { retry += 1 }
                }
            }
        }
        if count(.all) > 0 {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(Filter.allCases, id: \.self) { item in
                        CatalogFilter(title: String(localized: String.LocalizationValue(item.rawValue)), count: count(item),
                                      selected: filter == item) { filter = item }
                            .accessibilityIdentifier("search.filter.\(item.rawValue)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 0.5) }
        }
        if !loading && error == nil && count(filter) == 0 { ContentUnavailableView.search(text: query) }
        if show(.playlists), !matchedPlaylists.isEmpty {
            sectionHeading(String(localized: "Плейлисты"))
            ForEach(matchedPlaylists) { playlist in
                NavigationLink { PlaylistDetailView(playlist: playlist) } label: {
                    Label(playlist.name, systemImage: "music.note.list").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("search.playlist." + playlist.id)
            }
        }
        if show(.artists), let artists = result.artist, !artists.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                sectionHeading(String(localized: "Исполнители"))
                ForEach(artists) { artist in
                    NavigationLink { ArtistDetailView(artist: artist) } label: {
                        HStack(spacing: 14) {
                            Cover(id: artist.coverArt, size: 48).clipShape(Circle())
                            Text(artist.name).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                        }.foregroundStyle(Theme.primary).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.id(Filter.artists)
        }
        if show(.albums), count(.albums) > 0 {
            LazyVStack(alignment: .leading, spacing: 14) {
                sectionHeading(String(localized: "Альбомы"))
                ForEach(matchedDeviceAlbums) { album in
                    NavigationLink { DeviceAlbumView(album: album) } label: {
                        Label(album.title, systemImage: "square.stack").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityIdentifier("search.device-album." + album.id)
                }
                ForEach(result.album ?? []) { AlbumRow(album: $0) }
            }.id(Filter.albums)
        }
        if show(.songs), let songs = result.song, !songs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                sectionHeading(String(localized: "Треки"))
                #if targetEnvironment(macCatalyst)
                MacSongTable(songs: songs) { index in playSearchResult(songs, at: index) }
                #else
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song) { playSearchResult(songs, at: index) }
                }
                #endif
            }.id(Filter.songs)
        }
        if morePage != nil, filter != .playlists, error == nil {
            Button(String(localized: "Показать ещё")) { Task { await nextPage() } }
                .disabled(loadingNext).frame(minHeight: 44)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                CatalogHeading(title: String(localized: "Поиск"))
                CatalogSearchField(text: $query, focused: $searchFocused, submit: remember)
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.radius(8))
                            .strokeBorder(searchFocused ? Theme.accent : Theme.divider, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4)
            .frame(maxWidth: 860, alignment: .leading)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if emptyQuery { discovery } else { matches }
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background).navigationTitle(String(localized: "Поиск")).navigationBarTitleDisplayMode(.inline)
        #if targetEnvironment(macCatalyst)
        .toolbar { ToolbarItem(placement: .principal) { ListeningWordmark() } }
        #else
        .toolbar(.hidden, for: .navigationBar)
        #endif
            .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
            .task(id: request) {
                let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
                result = SearchResult(); error = nil; loading = false; morePage = nil; loadingNext = false
                guard !value.isEmpty else { filter = .all; return }
                let local = deviceSongs.filter { "\($0.title) \($0.artist ?? "") \($0.album ?? "")".localizedCaseInsensitiveContains(value) }
                result.song = local
                if library.isDemo || library.isOffline {
                    result.album = library.albums.filter { [$0.name, $0.artist].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(value) } }
                    result.artist = library.artists.filter { $0.name.localizedCaseInsensitiveContains(value) }
                    if library.isDemo {
                        result.song = local + library.albums.flatMap { DemoLibrary.songs(for: $0) }.filter { song in
                            [song.title, song.artist, song.album].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(value) }
                        }
                    }
                    return
                }
                guard let client = library.client, !library.isOffline else { return }
                loading = true
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    let remote = try await client.search(value)
                    try Task.checkCancellation()
                    var cursor = SearchCursor()
                    morePage = cursor.advance(after: remote) ? cursor : nil
                    result.append(remote)
                    loading = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = LibraryStore.message(error); loading = false
                }
            }
    }
}
