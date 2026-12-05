import SwiftUI
import UniformTypeIdentifiers

struct DeviceLibraryView: View {
    private var local: LocalLibrary { .shared }

    var body: some View {
        let songs = local.songs
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                addButton(String(localized: "Файлы"), "doc.badge.plus", .files)
                addButton(String(localized: "Папка"), "folder.badge.plus", .folder)
                addButton(String(localized: "По ссылке"), "link.badge.plus", .link)
                addButton(String(localized: "Браузер"), "safari", .browser)
            }
            if local.isImporting { HStack { ProgressView(); Text(String(localized: "Добавляю музыку…")).font(.caption).foregroundStyle(Theme.secondary) } }
            if !songs.isEmpty {
                Text(String(localized: "\(songs.count) треков · \(ByteCountFormatter.string(fromByteCount: Int64(local.totalSize), countStyle: .file))"))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            DeviceMusicCollection(songs: songs)
        }
    }

    /// Where the files can come from differs per platform: on a Mac the folder is right there in Finder.
    fileprivate static var hint: String {
        #if targetEnvironment(macCatalyst)
        String(localized: "Добавь файлы или папку кнопками выше, скачай по ссылке или через браузер, или положи файлы в папку Nocturne Player → Music в Finder. Поддерживаются MP3, M4A, AAC, ALAC, FLAC, WAV.")
        #else
        String(localized: "Добавь файлы или папку кнопками выше, скачай по ссылке или через браузер, отправь через «Поделиться → Nocturne Player» из любого приложения или скопируй с Mac в Finder: \(Device.name) → Файлы → Nocturne Player → Music. Поддерживаются MP3, M4A, AAC, ALAC, FLAC, WAV.")
        #endif
    }

    private func addButton(_ title: String, _ icon: String, _ source: AddMusicCoordinator.Source) -> some View {
        Button { AddMusicCoordinator.shared.request = source } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(12)))
        }.buttonStyle(.plain).disabled(local.isImporting)
    }
}

private struct DeviceMusicCollection: View {
    private enum Presentation: String { case tracks, albums }

    let songs: [Song]
    @AppStorage("library.devicePresentation") private var presentation = Presentation.tracks

    var body: some View {
        Picker(String(localized: "Вид медиатеки"), selection: $presentation) {
            Text(String(localized: "Треки")).tag(Presentation.tracks)
            Text(String(localized: "Альбомы")).tag(Presentation.albums)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("device.library-view")
        switch presentation {
        case .tracks:
            if songs.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "На \(Device.name) пока нет музыки"), systemImage: Device.icon)
                } description: {
                    Text(DeviceLibraryView.hint)
                }
            } else {
                PlayButtons(songs: songs)
                DeviceTrackList(songs: songs)
            }
        case .albums:
            DeviceAlbumsView()
        }
    }
}

private struct DeviceTrackList: View {
    let songs: [Song]
    var albumID: String? = nil
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library

    var body: some View {
        #if targetEnvironment(macCatalyst)
        MacSongTable(songs: songs, action: play)
        #else
        LazyVStack(spacing: 8) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                SongRow(song: song) { play(index) }
                    .accessibilityIdentifier("device.track.\(song.id)")
            }
        }
        #endif
    }

    private func play(_ index: Int) {
        player.play(songs, at: index, shuffle: false, client: library.client, deviceAlbumID: albumID)
    }
}

private struct DeviceAlbumsView: View {
    private let local = LocalLibrary.shared
    @State private var creating = false

    var body: some View {
        let availableSongs = local.songs
        Button { creating = true } label: {
            Label(String(localized: "Создать альбом"), systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered).disabled(availableSongs.isEmpty)
        .accessibilityIdentifier("device.create-album")
        .sheet(isPresented: $creating) { DeviceAlbumCreator(songs: availableSongs).modifier(PresentedAppearance()) }
        if local.albums.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "Альбомов нет"), systemImage: "square.stack")
            } description: {
                Text(String(localized: "Собери свой альбом из треков, добавленных на устройство."))
            }
            .accessibilityIdentifier("device.albums-empty")
        } else {
            grid
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 230), spacing: 16)], spacing: 22) {
            ForEach(local.albums) { album in
                let songs = album.songs
                NavigationLink { DeviceAlbumView(album: album) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { GeometryReader { proxy in Cover(id: songs.first { $0.coverArt != nil }?.coverArt, size: proxy.size.width) } }
                        Text(album.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.primary).lineLimit(1)
                        Text(String(localized: "Треков: \(songs.count)")).font(.caption).foregroundStyle(Theme.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("device.album.\(album.id)")
            }
        }
    }
}

private struct DeviceAlbumCreator: View {
    let songs: [Song]
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingName: Bool
    @State private var name = ""
    @State private var selection: Set<String> = []
    @State private var error: String?

    var body: some View {
        let chosen = songs.filter { selection.contains($0.id) }
        let allSelected = !songs.isEmpty && chosen.count == songs.count
        NavigationStack {
            List {
                TextField(String(localized: "Название альбома"), text: $name)
                    .focused($editingName)
                    .submitLabel(.done).onSubmit { editingName = false }
                    .accessibilityIdentifier("device.album-name")
                Section {
                    Button(allSelected ? String(localized: "Снять выбор") : String(localized: "Выбрать все")) {
                        editingName = false
                        selection = allSelected ? [] : Set(songs.map(\.id))
                    }
                    .accessibilityIdentifier("device.album-select-all")
                    ForEach(songs) { song in
                        let selected = selection.contains(song.id)
                        Button {
                            editingName = false
                            if selected { selection.remove(song.id) } else { selection.insert(song.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? Theme.accent : Theme.secondary).accessibilityHidden(true)
                                VStack(alignment: .leading) {
                                    Text(song.title).foregroundStyle(Theme.primary)
                                    if let artist = song.artist { Text(artist).font(.subheadline).foregroundStyle(Theme.secondary) }
                                }
                                Spacer()
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("device.album-choice.\(song.id)")
                    }
                } header: {
                    Text(String(localized: "Выбрано: \(chosen.count)"))
                }
            }
            .navigationTitle(String(localized: "Создать альбом")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Отмена")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Создать")) {
                        do {
                            try LocalLibrary.shared.createAlbum(name, songIDs: chosen.map(\.id))
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chosen.isEmpty)
                    .accessibilityIdentifier("device.album-save")
                }
            }
        }
        .alert(String(localized: "Не удалось создать альбом"),
               isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(String(localized: "OK")) { error = nil }
        } message: { Text(error ?? "") }
    }
}

struct DeviceAlbumView: View {
    let album: DeviceAlbum
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var error: String?
    var body: some View {
        let songs = album.songs
        ScrollView {
            VStack(spacing: 22) {
                Cover(id: songs.first { $0.coverArt != nil }?.coverArt, size: 240).padding(.top, 12)
                VStack(spacing: 6) {
                    Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(String(localized: "Треков: \(songs.count)")).font(.caption).foregroundStyle(Theme.secondary)
                }
                PlayButtons(songs: songs, deviceAlbumID: album.id)
                DeviceTrackList(songs: songs, albumID: album.id)
                if let error { Text(error).foregroundStyle(.red) }
            }.padding(24)
        }.background(Theme.background).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(String(localized: "Удалить альбом"), role: .destructive) { confirmDelete = true }
                    } label: { Label(String(localized: "Ещё"), systemImage: "ellipsis.circle") }
                }
            }
            .confirmationDialog(String(localized: "Удалить «\(album.title)»?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(String(localized: "Удалить альбом"), role: .destructive) {
                    do { try LocalLibrary.shared.deleteAlbum(album.id); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
            } message: { Text(String(localized: "Треки останутся в медиатеке.")) }
    }
}

struct DeviceListeningOverview: View {
    let wide: Bool
    let openQueue: () -> Void
    @Environment(PlayerStore.self) private var player
    private var local: LocalLibrary { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(String(localized: "Обзор")).font(Theme.listeningMono(.title, weight: .semibold)).fontDesign(nil)
                .foregroundStyle(Theme.primary).accessibilityAddTraits(.isHeader)
            if let song = player.current, player.isPlaying || (local.tracks[song.id] != nil && available(song)) {
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                layout {
                    DeviceListeningCard(song: song, isCurrent: true, action: player.toggle)
                    upcoming.frame(maxWidth: wide ? 360 : .infinity, alignment: .leading)
                }
            } else {
                let songs = local.recentlyAdded
                if let index = songs.firstIndex(where: { available($0) }) {
                    DeviceListeningCard(song: songs[index], isCurrent: false) {
                        player.play(songs, at: index, shuffle: false, client: nil)
                    }
                } else {
                    ContentUnavailableView {
                        Label(songs.isEmpty ? String(localized: "Добавь свою музыку") : String(localized: "Нет доступных треков"), systemImage: "music.note.house")
                    } description: {
                        Text(songs.isEmpty ? String(localized: "Открой файлы на устройстве или вставь ссылку на аудиофайл.") : String(localized: "Для воспроизведения по ссылке нужен интернет."))
                    } actions: {
                        AddMusicMenu(showsTitle: true).frame(maxWidth: 240, minHeight: 44).buttonStyle(.bordered)
                            .accessibilityIdentifier("home.device.add")
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func available(_ song: Song) -> Bool {
        // При первом показе корневой экран ещё может подключать источник файлов к плееру.
        player.isPlayable(song) || (player.localFile == nil && local.url(for: song.id) != nil)
    }

    private var upcoming: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack { queueHeading; Spacer(minLength: 8); queueButton }
                VStack(alignment: .leading, spacing: 0) { queueHeading; queueButton }
            }
            ForEach(player.queue.upcoming.prefix(2)) { entry in
                SongRow(song: entry.song, isCurrent: false) { player.select(entry.id) }
                    .accessibilityIdentifier("home.device.next.\(entry.song.id)")
            }
            if player.queue.upcoming.isEmpty {
                Text(String(localized: "Дальше ничего нет")).font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
    }

    private var queueHeading: some View {
        Text(String(localized: "Дальше в очереди")).font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil)
            .foregroundStyle(Theme.primary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private var queueButton: some View {
        Button(action: openQueue) {
            HStack(spacing: 5) { Text(String(localized: "Вся очередь")); Image(systemName: "arrow.right") }
                .font(.subheadline).frame(minHeight: 44)
        }.buttonStyle(.plain).foregroundStyle(Theme.accent).accessibilityIdentifier("home.device.queue")
    }
}

private struct DeviceListeningCard: View {
    let song: Song
    let isCurrent: Bool
    let action: () -> Void
    @Environment(PlayerStore.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let playing = isCurrent && player.isPlaying
        VStack(alignment: .leading, spacing: 7) {
            Text(isCurrent ? (playing ? String(localized: "Сейчас играет") : String(localized: "На паузе")) : String(localized: "Из медиатеки"))
                .font(Theme.listeningMono(.subheadline)).fontDesign(nil).foregroundStyle(Theme.secondary)
            Text(song.title).font(Theme.listeningMono(.title, weight: .semibold)).fontDesign(nil)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3).accessibilityIdentifier("home.device.title")
            if let artist = song.artist, !artist.isEmpty { Text(artist).font(.body).foregroundStyle(Theme.secondary) }
            if isCurrent {
                HStack(spacing: 5) {
                    Text(verbatim: timeLabel(player.elapsed)).accessibilityIdentifier("home.device.elapsed")
                    if player.duration > 0 { Text(verbatim: "/ " + timeLabel(player.duration)) }
                }.font(Theme.listeningMono(.subheadline)).fontDesign(nil).monospacedDigit().foregroundStyle(Theme.secondary)
            }
            Button(action: action) {
                Label(isCurrent ? (playing ? String(localized: "Пауза") : String(localized: "Продолжить")) : String(localized: "Послушать добавленное"),
                      systemImage: playing ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold)).padding(.horizontal, 15).frame(minHeight: 46)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius(9))).foregroundStyle(Theme.onAccent)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.top, 6).accessibilityIdentifier(isCurrent ? "home.device.toggle" : "home.device.start")
        }
        .padding(20).frame(maxWidth: .infinity, minHeight: 192, alignment: .leading).foregroundStyle(Theme.primary)
        .background {
            Theme.surface.overlay(alignment: .topTrailing) {
                RecordArtwork(cover: song.coverArt, size: 208, spinning: false).offset(x: 62, y: -45)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.37), .init(color: .black.opacity(0.25), location: 0.70), .init(color: .black.opacity(0.52), location: 1)], startPoint: .leading, endPoint: .trailing))
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius(12)))
    }
}

struct OfflineHomeSection: View {
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        let local = LocalLibrary.shared
        let songs = local.songs.filter { local.url(for: $0.id) != nil } + downloads.songs
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.slash").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Нет связи с сервером")).font(.subheadline.weight(.semibold))
                    Text(String(localized: "Показано то, что есть на \(Device.name) и в загрузках.")).font(.caption).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Button(String(localized: "Повторить")) { Task { await library.refresh() } }.font(.callout)
            }.padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(14)))
            if !songs.isEmpty {
                Text(String(localized: "Доступно без сети")).font(.title2.bold())
                DeviceMusicCollection(songs: songs)
            }
        }
    }
}
