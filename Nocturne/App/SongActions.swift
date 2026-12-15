import SwiftUI
import AVFAudio
#if targetEnvironment(macCatalyst)
import CoreAudio
#endif

/// Menu items shared by song rows, album headers and the player: queueing, favourites, playlists.
struct SongActions: View {
    let songs: [Song]
    var showInformation: ((Song) -> Void)? = nil
    @Binding var addToPlaylist: Bool
    var onCommand: (() -> Void)? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        if songs.count == 1, let song = songs.first {
            Button { if let showInformation { showInformation(song) } else { player.informationSong = song } } label: {
                Label(String(localized: "Информация о треке"), systemImage: "info.circle")
            }
            if library.isConnected, !LocalLibrary.isLocal(song.id), !song.id.hasPrefix("radio:"), !song.id.hasPrefix("radio-") {
                Button { onCommand?(); player.repair(song) } label: {
                    Label(String(localized: "Перескачать и перезапустить"), systemImage: "arrow.clockwise.circle")
                }.disabled(player.repairingSongID != nil || downloads.active[song.id] != nil || !player.network.isOnline)
            }
        }
        let onDevice = songs.allSatisfy { LocalLibrary.isLocal($0.id) }
        Button { onCommand?(); player.playNext(songs, client: library.client) } label: { Label(String(localized: "Играть следующим"), systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { onCommand?(); player.addToQueue(songs, client: library.client) } label: { Label(String(localized: "В конец очереди"), systemImage: "text.append") }
        if onDevice {
            let links = songs.compactMap { song -> WebAudioAddress? in
                guard LocalLibrary.shared.url(for: song.id) == nil else { return nil }
                return LocalLibrary.shared.tracks[song.id]?.web?.address
            }
            if !links.isEmpty {
                Button {
                    onCommand?()
                    for link in links { WebImport.download(link, player: player) }
                } label: { Label(String(localized: "Сохранить для офлайна"), systemImage: "arrow.down.circle") }
            }
            if songs.count == 1, let song = songs.first, LocalLibrary.shared.tracks[song.id]?.web != nil,
               LocalLibrary.shared.url(for: song.id) != nil {
                Button(role: .destructive) {
                    onCommand?()
                    do { try LocalLibrary.shared.removeWebCopy(song.id) }
                    catch { player.error = error.localizedDescription }
                } label: { Label(String(localized: "Удалить загрузку"), systemImage: "arrow.down.circle") }
            }
            Button(role: .destructive) { onCommand?(); LocalLibrary.shared.remove(songs) } label: {
                Label(String(localized: "Удалить с \(Device.name)"), systemImage: "trash")
            }
        }
        if !onDevice, songs.count == 1, let song = songs.first, let client = library.client {
            Button {
                onCommand?()
                Task {
                    do {
                        let similar = try await client.similarSongs(to: song.id).filter { $0.id != song.id }
                        guard !similar.isEmpty else {
                            player.show(String(localized: "Похожих треков нет — нужен Last.fm в Navidrome")); return
                        }
                        player.play([song] + similar, shuffle: false, client: client)
                        player.show(String(localized: "Микс: \(similar.count + 1) треков"))
                    } catch { player.error = LibraryStore.message(error) }
                }
            } label: { Label(String(localized: "Микс по треку"), systemImage: "dot.radiowaves.left.and.right") }
            Menu {
                ForEach(0...5, id: \.self) { stars in
                    Button {
                        onCommand?()
                        Task {
                            do { try await client.setRating(songID: song.id, rating: stars); player.show(stars == 0 ? String(localized: "Оценка снята") : String(localized: "Оценка: \(stars) из 5")) }
                            catch { player.error = LibraryStore.message(error) }
                        }
                    } label: {
                        if stars == (song.userRating ?? 0) { Label(stars == 0 ? String(localized: "Без оценки") : String(repeating: "★", count: stars), systemImage: "checkmark") }
                        else { Text(stars == 0 ? String(localized: "Без оценки") : String(repeating: "★", count: stars)) }
                    }
                }
            } label: { Label(String(localized: "Оценка"), systemImage: "star") }
            Button {
                onCommand?()
                Task {
                    do {
                        guard let url = try await client.createShare(songID: song.id) else { throw MusicError.invalidResponse }
                        ShareSheet.present([url])
                    } catch {
                        player.error = String(localized: "Не удалось создать ссылку. Проверь, что в Navidrome включён общий доступ (EnableSharing).")
                    }
                }
            } label: { Label(String(localized: "Поделиться"), systemImage: "square.and.arrow.up") }
        }
        if songs.count == 1, let song = songs.first, library.canStar(song) {
            let starred = library.isStarred(song)
            Button {
                onCommand?()
                Task {
                    do { try await library.setStarred(song, !starred); player.show(starred ? String(localized: "Убрано из любимых") : String(localized: "Добавлено в любимые")) }
                    catch { player.error = LibraryStore.message(error) }
                }
            } label: { Label(starred ? String(localized: "Убрать из любимых") : String(localized: "В любимые"), systemImage: starred ? "heart.slash" : "heart") }
        }
        if (onDevice && !songs.isEmpty && !library.isDemo) || (library.isConnected && !library.isOffline && songs.allSatisfy({ !LocalLibrary.isLocal($0.id) })) {
            Button { addToPlaylist = true } label: { Label(String(localized: "Добавить в плейлист…"), systemImage: "music.note.list") }
        }
        if library.client != nil, !onDevice {
            let missing = songs.filter { !downloads.isDownloaded($0) }
            if !missing.isEmpty {
                Button { onCommand?(); downloads.download(missing); player.show(missing.count == 1 ? String(localized: "Загрузка началась") : String(localized: "Загружается треков: \(missing.count)")) } label: {
                    Label(songs.count == 1 ? String(localized: "Скачать") : String(localized: "Скачать все"), systemImage: "arrow.down.circle")
                }
            }
            if songs.contains(where: { downloads.items[$0.id]?.automatic == true }) {
                Button { onCommand?(); downloads.download(songs) } label: { Label(String(localized: "Сохранить для офлайна"), systemImage: "pin") }
            }
            if songs.contains(where: { downloads.isDownloaded($0) && !library.pinnedSongIDs.contains($0.id) }) {
                Button(role: .destructive) { onCommand?(); downloads.remove(songs) } label: {
                    Label(songs.count == 1 ? String(localized: "Удалить загрузку") : String(localized: "Удалить загрузки"), systemImage: "trash")
                }
            }
        }
    }
}

/// Picks an existing playlist or creates a new one for the given songs.
struct PlaylistPicker: View {
    let songs: [Song]
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var name = ""
    @State private var busy = false
    /// Set when shown as a panel instead of a sheet (Mac), where `dismiss` would close the player.
    var onClose: (() -> Void)?
    private func close() { if let onClose { onClose() } else { dismiss() } }

    private var destinations: [MusicPlaylist] {
        let local = LocalLibrary.shared
        if songs.allSatisfy({ LocalLibrary.isLocal($0.id) }) { return local.playlists }
        let mixed = local.playlists.filter { local.acceptsServerSongs($0.id) }
        return songs.contains(where: { LocalLibrary.isLocal($0.id) }) ? mixed : mixed + library.playlists
    }

    var body: some View {
        NavigationStack {
            List {
                Button { creating = true } label: { Label(String(localized: "Новый плейлист"), systemImage: "plus") }
                ForEach(destinations) { playlist in
                    Button {
                        run(String(localized: "Добавлено в «\(playlist.name)»")) { try await library.add(songs, to: playlist) }
                    } label: {
                        HStack(spacing: 12) {
                            Cover(id: playlist.coverArt, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(playlist.name).foregroundStyle(Theme.primary)
                                Text(String(localized: "Треков: \(playlist.songCount ?? 0)")).font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Theme.background)
            .disabled(busy)
            .navigationTitle(String(localized: "В плейлист")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Отмена")) { close() } } }
            .alert(String(localized: "Новый плейлист"), isPresented: $creating) {
                TextField(String(localized: "Название"), text: $name)
                Button(String(localized: "Создать")) {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    run(String(localized: "Плейлист «\(title)» создан")) { try await library.createPlaylist(name: title, songs: songs) }
                }
                Button(String(localized: "Отмена"), role: .cancel) {}
            }
            .task { await library.reloadPlaylists() }
        }
        .presentationDetents([.medium, .large])
    }

    private func run(_ success: String, _ action: @escaping () async throws -> Void) {
        busy = true
        Task {
            do { try await action(); player.show(success); close() }
            catch { player.error = LibraryStore.message(error) }
            busy = false
        }
    }
}

extension View {
    /// Long-press menu with song actions plus the playlist sheet it may open.
    func songActions(_ songs: [Song]) -> some View { modifier(SongActionsModifier(songs: songs)) }
}

private struct SongActionsModifier: ViewModifier {
    let songs: [Song]
    @State private var addToPlaylist = false
    func body(content: Content) -> some View {
        content
            .contextMenu { SongActions(songs: songs, addToPlaylist: $addToPlaylist) }
            .sheet(isPresented: $addToPlaylist) { PlaylistPicker(songs: songs) }
    }
}

struct Toast: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.primary)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.primary.opacity(0.1)))
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityAddTraits(.isStaticText)
    }
}

/// Presents the system share sheet from the top-most view controller.
@MainActor enum ShareSheet {
    static func present(_ items: [Any], onFinish: (@Sendable () -> Void)? = nil) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { onFinish?(); return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onFinish { controller.completionWithItemsHandler = { _, _, _, _ in onFinish() } }
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }
}

@MainActor struct PlaybackOutputInfo {
    let kinds: String
    let title: String
    let systemVolume: Float?
    let playerVolume: Float

    init(_ player: PlayerStore) {
        playerVolume = player.playbackVolume
        let session = AVAudioSession.sharedInstance()
        var ports = session.currentRoute.outputs.map { Self.describe($0.portType) }
        #if targetEnvironment(macCatalyst)
        if player.usesExternalPlayback || ports.contains(where: { $0.kind == "airplay" }) {
            ports = [("airplay", "AirPlay")]
            systemVolume = nil
        } else if let device = Self.macOutputDevice {
            if let transport = Self.read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal) {
                switch transport {
                case kAudioDeviceTransportTypeBuiltIn:
                    if !ports.contains(where: { ["speaker", "headphones", "line"].contains($0.kind) }) {
                        ports = [("builtin", String(localized: "Встроенный выход"))]
                    }
                case kAudioDeviceTransportTypeHDMI: ports = [("hdmi", "HDMI")]
                case kAudioDeviceTransportTypeDisplayPort: ports = [("displayport", "DisplayPort")]
                case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: ports = [("bluetooth", "Bluetooth")]
                case kAudioDeviceTransportTypeAirPlay: ports = [("airplay", "AirPlay")]
                case kAudioDeviceTransportTypeUSB: ports = [("usb", "USB")]
                default: break
                }
            }
            systemVolume = Self.macSystemVolume(device)
        } else {
            systemVolume = nil
        }
        #else
        systemVolume = session.outputVolume
        #endif
        kinds = ports.isEmpty ? "none" : ports.map(\.kind).joined(separator: ",")
        title = ports.isEmpty ? String(localized: "Нет активного выхода") : ports.map(\.title).joined(separator: ", ")
    }

    #if targetEnvironment(macCatalyst)
    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var bits: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: bits))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &bits) == noErr,
              size == MemoryLayout.size(ofValue: bits) else { return nil }
        return bits
    }

    private static var macOutputDevice: AudioDeviceID? {
        let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        return device == kAudioObjectUnknown ? nil : device
    }

    private static func macSystemVolume(_ device: AudioDeviceID) -> Float? {
        // На Mac AVAudioSession может показывать 100 % даже при выключенном системном звуке.
        if read(device, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) == 1 { return 0 }
        guard let bits = read(device, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput) else { return nil }
        let volume = Float(bitPattern: bits)
        return (0...1).contains(volume) ? volume : nil
    }
    #endif

    // В диагностику попадают только типы портов. Имя устройства может содержать имя владельца.
    private static func describe(_ port: AVAudioSession.Port) -> (kind: String, title: String) {
        switch port {
        case .builtInSpeaker: ("speaker", String(localized: "Встроенный динамик"))
        case .builtInReceiver: ("receiver", String(localized: "Разговорный динамик"))
        case .headphones: ("headphones", String(localized: "Проводные наушники"))
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: ("bluetooth", "Bluetooth")
        case .airPlay: ("airplay", "AirPlay")
        case .usbAudio: ("usb", "USB")
        case .HDMI: ("hdmi", "HDMI")
        case .carAudio: ("car", String(localized: "Автомобиль"))
        case .lineOut: ("line", String(localized: "Линейный выход"))
        default: ("other", String(localized: "Другой выход"))
        }
    }

    func percentage(_ volume: Float) -> String {
        if volume > 0 && volume < 0.01 { return "<" + Float(0.01).formatted(.percent) }
        return volume.formatted(.percent.precision(.fractionLength(0)))
    }
}

struct SongInformationView: View {
    let song: Song
    var onClose: (() -> Void)? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var rows: [(String, String)] {
        var values: [(String, String)] = [
            (String(localized: "Название"), song.title),
            (String(localized: "Исполнитель"), song.artist ?? "—"),
            (String(localized: "Источник"), player.playbackSource(for: song)),
            (String(localized: "Длительность в каталоге"), song.duration.map(timeLabel) ?? "—"),
            (String(localized: "Формат оригинала"), song.suffix?.uppercased() ?? "—"),
            (String(localized: "Битрейт оригинала"), song.bitRate.map { "\($0) kbps" } ?? "—"),
            (String(localized: "Частота оригинала"), song.samplingRate.map { "\($0) Hz" } ?? "—"),
            (String(localized: "Размер оригинала"), song.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
        ]
        if player.current?.id == song.id {
            values.insert((String(localized: "Длительность в плеере"), timeLabel(player.duration)), at: 4)
        }
        if let item = downloads.items[song.id] {
            values.append((String(localized: "Размер загрузки"), ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)))
        }
        return values
    }

    // Только явно разрешённые поля: ни подписанных URL, ни учётной записи, ни путей.
    private var diagnostics: String {
        var result: [String: String] = ["app": "Nocturne Player", "platform": "Apple", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", "title": song.title, "source": player.playbackSource(for: song)]
        if let duration = song.duration { result["catalogDurationSeconds"] = String(duration) }
        if player.current?.id == song.id {
            result["playerDurationSeconds"] = String(player.duration)
            result["positionSeconds"] = String(player.elapsed)
            result["playing"] = String(player.isPlaying)
            result["eqEnabled"] = String(AudioEffects.shared.settings.enabled)
            result["fadeSeconds"] = String(AudioEffects.shared.fadeSeconds)
            let gainMode = UserDefaults.standard.string(forKey: PlaybackSettings.replayGainKey).flatMap(ReplayGainMode.init) ?? .off
            result["replayGainMode"] = gainMode.rawValue
            let output = PlaybackOutputInfo(player)
            result["outputPortTypes"] = output.kinds
            if let volume = output.systemVolume { result["systemVolume"] = String(volume) }
            result["playerVolume"] = String(output.playerVolume)
            #if targetEnvironment(macCatalyst)
            result["appVolume"] = String(player.outputVolume)
            #endif
        }
        result["originalFormat"] = song.suffix
        return (try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        NavigationStack {
            List {
                if player.current?.id == song.id {
                    Section {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let output = PlaybackOutputInfo(player)
                            VStack(spacing: 10) {
                                LabeledContent(String(localized: "Вывод"), value: output.title)
                                if let volume = output.systemVolume {
                                    LabeledContent(String(localized: "Системная громкость"), value: output.percentage(volume))
                                }
                                #if targetEnvironment(macCatalyst)
                                LabeledContent(String(localized: "Громкость приложения"), value: output.percentage(Float(player.outputVolume)))
                                #endif
                                LabeledContent(String(localized: "Громкость плеера"), value: output.percentage(output.playerVolume))
                            }.padding(.vertical, 4)
                        }
                        Button { player.reportMissingSound() } label: {
                            Label(String(localized: "Пропал звук"), systemImage: "speaker.wave.2")
                        }.accessibilityIdentifier("track.restore-output")
                    } header: { Text(String(localized: "Вывод звука")) }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    LabeledContent(row.0, value: row.1).textSelection(.enabled)
                }
                if library.isConnected, !LocalLibrary.isLocal(song.id), !song.id.hasPrefix("radio-") {
                    Button {
                        if let onClose { onClose() } else { dismiss() }
                        player.repair(song)
                    } label: { Label(String(localized: "Перескачать и перезапустить"), systemImage: "arrow.clockwise.circle") }
                        .disabled(player.repairingSongID != nil || downloads.active[song.id] != nil || !player.network.isOnline)
                }
                Button {
                    UIPasteboard.general.string = diagnostics
                    copied = true
                } label: { Label(copied ? String(localized: "Скопировано") : String(localized: "Скопировать диагностику"), systemImage: "doc.on.doc") }
            }
            .navigationTitle(String(localized: "Информация о треке")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Готово")) { if let onClose { onClose() } else { dismiss() } } } }
        }
    }
}
