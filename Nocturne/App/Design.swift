import SwiftUI
import AVKit
import MediaPlayer

struct NocturneBrandIcon: View {
    let size: CGFloat

    var body: some View {
        Image("IconPreview-Default").resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension DemoLibrary {
    static func coverAsset(_ id: String?) -> String? {
        guard let id, let index = albums.firstIndex(where: { $0.coverArt == id }) else { return nil }
        return "ListeningCover" + String(index)
    }
}

struct Cover: View {
    let id: String?
    var size: CGFloat = 64
    @Environment(LibraryStore.self) private var library
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: (key: String, image: UIImage)?

    private var cacheKey: String? {
        guard let id, !(library.isDemo && DemoLibrary.coverAsset(id) != nil) else { return nil }
        if LocalLibrary.isLocal(id) { return ArtworkCache.key(account: "local", id: id, bucket: ArtworkCache.bucket(for: size, scale: displayScale)) }
        guard let client = library.client else { return nil }
        return ArtworkCache.key(account: client.credentials.account, id: id, bucket: ArtworkCache.bucket(for: size, scale: displayScale))
    }

    var body: some View {
        let key = cacheKey
        let image = key.flatMap { key in loaded?.key == key ? loaded?.image : ArtworkCache.memoryImage(key) }
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else if library.isDemo, let asset = DemoLibrary.coverAsset(id) { Image(asset).resizable().scaledToFill() }
            else {
                ZStack {
                    LinearGradient(colors: [Theme.surface, Theme.accent.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.28, weight: .light)).foregroundStyle(Theme.accent)
                }
            }
        }
        .frame(width: size, height: size).clipped().clipShape(RoundedRectangle(cornerRadius: Theme.radius(size > 100 ? 12 : 7)))
        .task(id: key) {
            guard let key, image == nil, let id else { return }
            let bucket = ArtworkCache.bucket(for: size, scale: displayScale)
            if LocalLibrary.isLocal(id) {
                if let fetched = await ArtworkCache.shared.localImage(id: id, bucket: bucket) { loaded = (key, fetched) }
                return
            }
            guard let client = library.client, let fetched = await ArtworkCache.shared.image(id: id, bucket: bucket, client: client), !Task.isCancelled else { return }
            loaded = (key, fetched)
        }
        .accessibilityHidden(true)
    }
}

/// Размер запроса учитывает обе стороны кадра, включая широкую обложку альбома.
struct SleeveImage: View {
    let id: String?
    var body: some View {
        GeometryReader { bounds in
            let side = max(bounds.size.width, bounds.size.height)
            Cover(id: id, size: side)
                .frame(width: bounds.size.width, height: bounds.size.height).clipped()
        }.accessibilityHidden(true)
    }
}

struct AlbumTile: View {
    let album: Album
    let width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Cover(id: album.coverArt, size: width)
            Text(album.name).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(album.artist ?? String(localized: "Неизвестный исполнитель")).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        }.frame(width: width, alignment: .leading)
    }
}

struct SongRow: View {
    let song: Song
    var number: Int? = nil
    var isCurrent: Bool? = nil
    var titleLineLimit = 1
    var action: () -> Void
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    var body: some View {
        let selected = isCurrent ?? (player.current?.id == song.id)
        let unavailable = !player.isPlayable(song)
        Button { unavailable ? player.show(String(localized: "Трек не скачан — недоступен без сети")) : action() } label: {
            HStack(spacing: 12) {
                if let number {
                    Group {
                        if selected {
                            Image(systemName: "waveform").foregroundStyle(Theme.accent)
                        } else {
                            Text(number, format: .number).foregroundStyle(Theme.secondary)
                        }
                    }.font(.caption.monospacedDigit()).frame(width: 26).accessibilityHidden(true)
                } else {
                    Cover(id: song.coverArt, size: 44)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(song.title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(selected ? Theme.accent : Theme.primary).lineLimit(titleLineLimit)
                    Text(song.artist ?? String(localized: "Неизвестный исполнитель")).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
                if number == nil, selected { Image(systemName: "waveform").foregroundStyle(Theme.accent) }
                DownloadBadge(state: downloads.state(of: song), downloaded: downloads.isDownloaded(song))
                Text(timeLabel(DownloadStore.shared.displayDuration(song) ?? 0)).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
            }.frame(minHeight: 48).padding(.vertical, 2).contentShape(Rectangle())
                .opacity(unavailable ? 0.4 : 1)
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .songActions([song])
            .accessibilityHint(unavailable ? String(localized: "Недоступен без сети") : "")
    }
}

struct SongFavoriteButton: View {
    let song: Song
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @State private var saving = false

    var body: some View {
        let starred = library.isStarred(song)
        Button {
            saving = true
            Task {
                defer { saving = false }
                do {
                    try await library.setStarred(song, !starred)
                    player.updateSong(id: song.id) { $0.starred = starred ? nil : "local" }
                } catch { player.error = LibraryStore.message(error) }
            }
        } label: {
            Image(systemName: starred ? "heart.fill" : "heart")
                .foregroundStyle(starred ? Theme.accent : Theme.secondary).frame(width: 44, height: 44)
        }.buttonStyle(.plain).disabled(saving || !library.canStar(song))
            .accessibilityLabel(starred ? String(localized: "Убрать из избранного") : String(localized: "В избранное"))
    }
}

#if targetEnvironment(macCatalyst)
// В таблице кнопка воспроизведения и сердечко — отдельные элементы, без вложенных Button.
struct MacSongTable: View {
    let songs: [Song]
    var showsAlbum = true
    var remove: ((Int) -> Void)? = nil
    var selection: Binding<Set<String>>? = nil
    var playlistID: String? = nil
    var action: (Int) -> Void
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let source = player.queue.current?.playlistTrack
        let isSource = playlistID != nil && source?.playlistID == playlistID
        let currentRow = isSource ? source?.row(in: songs) : nil
        LazyVStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("#").frame(width: 30)
                Text(String(localized: "Название")).frame(maxWidth: .infinity, alignment: .leading)
                if showsAlbum { Text(String(localized: "Альбом")).frame(width: 150, alignment: .leading) }
                Text(String(localized: "Время")).frame(width: 50, alignment: .trailing)
                Color.clear.frame(width: 44, height: 1)
                if remove != nil { Color.clear.frame(width: 32, height: 1) }
            }.font(.system(size: 13)).foregroundStyle(Theme.secondary).padding(.horizontal, 14).frame(height: 36)
            Divider()
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                MacSongTableRow(song: song, index: index, showsAlbum: showsAlbum, isPlaylist: playlistID != nil, selection: selection,
                                isCurrent: isSource ? currentRow == index : nil,
                                remove: remove.map { remove in { remove(index) } }, action: { action(index) })
                    .id(playlistID == nil ? AnyHashable(song.id) : AnyHashable(index))
            }
        }.background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(10)))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mac.song-table")
    }
}

private struct MacSongTableRow: View {
    let song: Song
    let index: Int
    let showsAlbum: Bool
    let isPlaylist: Bool
    var selection: Binding<Set<String>>? = nil
    var isCurrent: Bool? = nil
    var remove: (() -> Void)? = nil
    let action: () -> Void
    @Environment(PlayerStore.self) private var player

    var body: some View {
        let selected = isCurrent ?? (player.current?.id == song.id)
        let unavailable = !player.isPlayable(song)
        HStack(spacing: 14) {
            if let selection {
                Button {
                    if selection.wrappedValue.contains(song.id) { selection.wrappedValue.remove(song.id) }
                    else { selection.wrappedValue.insert(song.id) }
                } label: { Image(systemName: selection.wrappedValue.contains(song.id) ? "checkmark.circle.fill" : "circle") }
                    .accessibilityLabel(String(localized: "Выбрать") + " " + song.title)
            }
            Button {
                if unavailable { player.show(String(localized: "Трек не скачан — недоступен без сети")) }
                else { action() }
            } label: {
                HStack(spacing: 14) {
                    Group {
                        if selected { Image(systemName: "waveform").foregroundStyle(Theme.accent) }
                        else { Text("\(index + 1)").foregroundStyle(Theme.secondary) }
                    }.font(.system(size: 14)).frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title).font(.system(size: 16, weight: .medium)).foregroundStyle(selected ? Theme.accent : Theme.primary).lineLimit(1)
                        Text(song.artist ?? String(localized: "Неизвестный исполнитель")).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if showsAlbum {
                        Text(song.album ?? "—").font(.system(size: 14)).foregroundStyle(Theme.secondary).lineLimit(1).frame(width: 150, alignment: .leading)
                    }
                    Text(timeLabel(DownloadStore.shared.displayDuration(song) ?? 0)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.secondary).frame(width: 50, alignment: .trailing)
                }.frame(minHeight: 54).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier(isPlaylist ? "playlist.track.\(index)" : "mac.track.\(song.id)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            SongFavoriteButton(song: song)
            if let remove {
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle").foregroundStyle(Theme.secondary).frame(width: 32, height: 40)
                }.buttonStyle(.plain).accessibilityLabel(String(localized: "Удалить из плейлиста"))
            }
        }
        .padding(.horizontal, 14)
        .background(selected ? Theme.accent.opacity(0.08) : .clear)
        .opacity(unavailable ? 0.4 : 1)
        .songActions([song])
    }
}
#endif

struct DownloadBadge: View {
    let state: DownloadStore.State?
    let downloaded: Bool
    var body: some View {
        Group {
            switch state {
            case .downloading(let fraction):
                ZStack {
                    Circle().stroke(Theme.secondary.opacity(0.3), lineWidth: 2)
                    Circle().trim(from: 0, to: fraction).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                }.frame(width: 14, height: 14).accessibilityLabel(String(localized: "Загружается"))
            case .queued: Image(systemName: "clock").foregroundStyle(Theme.secondary).accessibilityLabel(String(localized: "В очереди на загрузку"))
            case .waitingForSpace: Image(systemName: "internaldrive").foregroundStyle(Theme.secondary).accessibilityLabel(String(localized: "Ожидает свободного места"))
            case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityLabel(String(localized: "Ошибка загрузки"))
            case nil:
                if downloaded { Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent).accessibilityLabel(String(localized: "Скачано")) }
            }
        }.font(.caption)
    }
}

func timeLabel(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "0:00" }
    let value = max(0, Int(seconds))
    return "\(value / 60):\(String(format: "%02d", value % 60))"
}

struct RoutePicker: UIViewRepresentable {
    var customLabel = false
    var routeName = ""

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        if customLabel {
            picker.accessibilityIdentifier = "player.output"
            picker.accessibilityLabel = String(localized: "Выбрать аудиоустройство")
        }
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        // В нижнем ряду подпись и символ рисует SwiftUI, но всю ячейку нажимает сам системный picker.
        picker.tintColor = customLabel ? .clear : UIColor(Theme.secondary)
        picker.activeTintColor = customLabel ? .clear : UIColor(Theme.accent)
        if customLabel { picker.accessibilityValue = routeName }
    }
}

#if targetEnvironment(macCatalyst)
/// macOS controls the system volume itself; MPVolumeView doesn't exist there.
struct VolumeSlider: View {
    var body: some View { EmptyView() }
}
#else
struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        MPVolumeView()
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.tintColor = UIColor(Theme.accent)
    }
}
#endif
