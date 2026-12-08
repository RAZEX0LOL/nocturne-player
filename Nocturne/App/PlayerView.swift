import SwiftUI
import AVFoundation

struct MiniPlayer: View {
    var nativeAccessory = false
    var openQueue: (() -> Void)?
    let open: () -> Void
    @Environment(PlayerStore.self) private var player

    var body: some View {
        if let song = player.current {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Cover(id: song.coverArt, size: nativeAccessory ? 36 : 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title).font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary).lineLimit(1)
                            Text(song.artist ?? "").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(String(localized: "Открыть плеер: \(song.title)"))
                    .accessibilityIdentifier("player.open")
                Button { player.toggle() } label: {
                    if player.isBuffering { ProgressView().frame(width: 44, height: 44) }
                    else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.onAccent)
                            .frame(width: 38, height: 38).background(Theme.accent, in: Circle()).frame(width: 44, height: 44)
                    }
                }.accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                if let openQueue {
                    Button(action: openQueue) { Image(systemName: "list.bullet").frame(width: 40, height: 44) }
                        .accessibilityLabel(String(localized: "Очередь")).accessibilityIdentifier("mini.queue")
                }
                if Appearance.shared.miniButton == .forward15 {
                    Button { player.seek(player.elapsed + 15) } label: { Image(systemName: "goforward.15").frame(width: 36, height: 44) }
                        .accessibilityLabel(String(localized: "Вперёд на 15 секунд"))
                } else {
                    Button { player.advance() } label: { Image(systemName: "forward.end.fill").frame(width: 36, height: 44) }
                        .accessibilityLabel(String(localized: "Следующий трек"))
                }
            }.padding(.horizontal, 12).padding(.vertical, nativeAccessory ? 0 : 5)
                .buttonStyle(.plain).foregroundStyle(Theme.primary)
                .background {
                    if !nativeAccessory {
                        RoundedRectangle(cornerRadius: Theme.radius(16)).fill(Theme.surface)
                            .overlay { RoundedRectangle(cornerRadius: Theme.radius(16)).strokeBorder(Theme.divider, lineWidth: 1) }
                    }
                }
        }
    }
}

#if targetEnvironment(macCatalyst)
private struct TransportChrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macCatalyst 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(Theme.raised, in: Capsule())
        }
    }
}

struct MacPlayerBar: View {
    let openQueue: () -> Void
    let open: () -> Void
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @State private var scrubbing = false
    @State private var position = 0.0
    @State private var saving = false
    @State private var lyrics = false

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 24) {
                track.frame(width: geometry.size.width * 0.27)
                transport.frame(maxWidth: .infinity)
                utilities.frame(width: geometry.size.width * 0.23)
            }.frame(maxHeight: .infinity)
        }
        .frame(height: 110).padding(.horizontal, 20)
        .background(Theme.surface)
        .foregroundStyle(Theme.primary)
        .buttonStyle(.plain)
        .sheet(isPresented: $lyrics) {
            LyricsView().frame(minWidth: 650, minHeight: 600).appStores(library, player, downloads)
        }
    }

    private var track: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Cover(id: player.current?.coverArt, size: 64)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(player.current?.title ?? String(localized: "Ничего не играет"))
                            .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(player.current?.artist ?? "").font(.system(size: 14)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.disabled(player.current == nil).accessibilityLabel(String(localized: "Открыть плеер"))
                .accessibilityIdentifier("player.open")
            Button {
                guard let song = player.current else { return }
                saving = true
                Task {
                    do {
                        let starred = !library.isStarred(song)
                        try await library.setStarred(song, starred)
                        player.updateSong(id: song.id) { $0.starred = starred ? "local" : nil }
                    } catch { player.error = LibraryStore.message(error) }
                    saving = false
                }
            } label: {
                Image(systemName: player.current.map { library.isStarred($0) } == true ? "heart.fill" : "heart")
                    .foregroundStyle(Theme.accent).frame(width: 30, height: 36)
            }.disabled(saving || player.current.map { !library.canStar($0) } != false)
                .accessibilityLabel(player.current.map { library.isStarred($0) } == true ? String(localized: "Убрать из избранного") : String(localized: "В избранное"))
        }
    }

    private var transport: some View {
        VStack(spacing: 5) {
            HStack(spacing: 22) {
                Button { player.shuffle.toggle() } label: {
                    Image(systemName: player.shuffle ? "shuffle.circle.fill" : "shuffle").foregroundStyle(player.shuffle ? Theme.accent : Theme.secondary)
                }.accessibilityLabel(player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"))
                .accessibilityAddTraits(player.shuffle ? .isSelected : [])
                Button { player.previous() } label: { Image(systemName: "backward.end.fill") }
                    .accessibilityLabel(String(localized: "Предыдущий трек"))
                Button { player.toggle() } label: {
                    ZStack {
                        Circle().fill(Theme.accent).frame(width: 48, height: 48)
                        if player.isBuffering { ProgressView().tint(Theme.onAccent) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").foregroundStyle(Theme.onAccent) }
                    }
                }.accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                    .accessibilityIdentifier("player.toggle")
                Button { player.advance() } label: { Image(systemName: "forward.end.fill") }
                    .accessibilityLabel(String(localized: "Следующий трек")).accessibilityIdentifier("player.next")
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : player.repeatMode == .all ? "repeat.circle.fill" : "repeat")
                        .foregroundStyle(player.repeatMode == .off ? Theme.secondary : Theme.accent)
                }.accessibilityLabel(player.repeatMode == .off ? String(localized: "Повтор выключен") : player.repeatMode == .one ? String(localized: "Повтор одного трека") : String(localized: "Повтор всей очереди"))
            }.font(.system(size: 20)).padding(.horizontal, 14).padding(.vertical, 2)
                .modifier(TransportChrome())
            HStack(spacing: 10) {
                Text(timeLabel(scrubbing ? position : player.elapsed)).frame(width: 42, alignment: .trailing)
                    .accessibilityIdentifier("player.elapsed")
                Slider(value: Binding(get: { scrubbing ? position : min(player.elapsed, max(player.duration, 1)) }, set: { position = $0 }), in: 0...max(player.duration, 1)) { editing in
                    if editing { position = player.elapsed }
                    scrubbing = editing
                    if !editing { player.seek(position) }
                }.disabled(player.isLive).accessibilityLabel(String(localized: "Позиция воспроизведения"))
                Text(player.isLive ? String(localized: "ПРЯМОЙ ЭФИР") : timeLabel(player.duration)).frame(minWidth: 42, alignment: .leading)
            }.font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.secondary)
        }.disabled(player.current == nil)
    }

    private var utilities: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                SpeedMenu()
                Button { lyrics = true } label: { Image(systemName: "quote.bubble") }
                    .accessibilityLabel(String(localized: "Текст песни")).disabled(player.current == nil)
                Button(action: openQueue) { Image(systemName: "list.bullet") }
                    .accessibilityLabel(String(localized: "Очередь")).accessibilityIdentifier("mac.queue")
                RoutePicker().frame(width: 30, height: 30).accessibilityLabel(String(localized: "Выбрать аудиоустройство"))
            }.font(.system(size: 18))
            HStack(spacing: 8) {
                Image(systemName: player.outputVolume == 0 ? "speaker.slash" : "speaker.wave.2").foregroundStyle(Theme.secondary)
                Slider(value: Binding(get: { player.outputVolume }, set: { player.outputVolume = $0 }), in: 0...1)
                    .accessibilityLabel(String(localized: "Громкость"))
            }.frame(maxWidth: 180)
        }
    }
}
#endif

struct RecordArtwork: View {
    let cover: String?
    let size: CGFloat
    let spinning: Bool
    @State private var start: Date?
    @State private var played: TimeInterval = 0

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [Color(white: 0.09), Color(white: 0.22), Color(white: 0.07),
                                                     Color(white: 0.13), Color(white: 0.30), Color(white: 0.09)],
                                           center: .center, angle: .degrees(-25)))
            Canvas { context, bounds in
                let rect = CGRect(origin: .zero, size: bounds)
                var grooves = Path()
                for inset in stride(from: 2.0, to: bounds.width * 0.26, by: 2.5) {
                    grooves.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
                }
                context.stroke(grooves, with: .color(.white.opacity(0.16)), lineWidth: 0.7)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !spinning)) { tick in
                let seconds = played + (start.map { max(0, tick.date.timeIntervalSince($0)) } ?? 0)
                Cover(id: cover, size: size * 0.44).clipShape(Circle())
                    .rotationEffect(.degrees(seconds.truncatingRemainder(dividingBy: 24) * 15))
            }
            Circle().fill(Color(white: 0.09)).frame(width: size * 0.025, height: size * 0.025)
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.7) }
            Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.7)
        }
        .frame(width: size, height: size)
        .onChange(of: spinning, initial: true) { _, playing in
            let now = Date()
            if playing { start = now }
            else if let start { played += now.timeIntervalSince(start); self.start = nil }
        }
    }
}

private enum AudioEnvelope {
    nonisolated static func read(_ url: URL) -> [Float]? {
        guard url.isFileURL, !Task.isCancelled,
              let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              file.length > 0 else { return nil }
        let count = min(80, Int(file.length))
        // Выборка ограничена и у многочасовой записи. Окна идут через равные интервалы всего трека.
        let window = AVAudioFrameCount(min(1024, max(1, file.length / Int64(count))))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: window) else { return nil }
        let channels = Int(file.processingFormat.channelCount)
        var amplitudes: [Float] = []
        for index in 0..<count {
            guard !Task.isCancelled else { return nil }
            file.framePosition = Int64(Double(index) / Double(max(1, count - 1)) * Double(file.length - Int64(window)))
            do { try file.read(into: buffer, frameCount: window) } catch { return nil }
            guard let data = buffer.floatChannelData, buffer.frameLength > 0, channels > 0 else { return nil }
            var energy: Float = 0
            for channel in 0..<channels {
                for frame in 0..<Int(buffer.frameLength) {
                    let sample = data[channel][frame]
                    energy += sample * sample
                }
            }
            let rms = sqrt(energy / Float(Int(buffer.frameLength) * channels))
            amplitudes.append(rms.isFinite ? rms : 0)
        }
        let peak = amplitudes.max() ?? 0
        return peak > 0 ? amplitudes.map { $0 / peak } : amplitudes
    }
}

// UISlider оставляет системными drag, VoiceOver и переключатели, меняется только рисунок шкалы.
private final class WaveformControl: UISlider {
    var amplitudes: [Float] = []

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let track = trackRect(forBounds: bounds)
        let first = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
        let last = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
        let played = CGFloat(value / max(maximumValue, .leastNonzeroMagnitude))
        let inactive = UIColor(Theme.secondary).withAlphaComponent(0.55)
        if amplitudes.isEmpty {
            let rail = CGRect(x: min(first, last), y: bounds.midY - 1.5, width: abs(last - first), height: 3)
            context.setFillColor(inactive.cgColor)
            context.fill(rail)
            let playhead = first + (last - first) * played
            context.setFillColor(tintColor.cgColor)
            context.fill(CGRect(x: min(first, playhead), y: rail.minY, width: abs(playhead - first), height: rail.height))
            return
        }
        let step = (last - first) / CGFloat(amplitudes.count)
        context.setLineWidth(max(1, abs(step) * 0.50))
        context.setLineCap(.round)
        for (index, amplitude) in amplitudes.enumerated() {
            let center = CGFloat(index) + 0.5
            let x = first + center * step
            let height = max(1, CGFloat(amplitude) * 13)
            context.setStrokeColor((center / CGFloat(amplitudes.count) <= played ? tintColor : inactive).cgColor)
            context.move(to: CGPoint(x: x, y: bounds.midY - height))
            context.addLine(to: CGPoint(x: x, y: bounds.midY + height))
            context.strokePath()
        }
    }
}

private struct WaveformSeekBar: UIViewRepresentable {
    let amplitudes: [Float]
    let duration: Double
    let elapsed: Double
    @Binding var scrubbing: Bool
    @Binding var position: Double
    let seek: (Double) -> Void

    @MainActor final class Coordinator: NSObject {
        var bar: WaveformSeekBar
        init(_ bar: WaveformSeekBar) { self.bar = bar }
        @objc func changed(_ slider: UISlider) {
            bar.scrubbing = slider.isTracking
            bar.position = Double(slider.value)
            if !slider.isTracking { bar.seek(bar.position) }
            slider.setNeedsDisplay()
        }
        @objc func ended(_ slider: UISlider) {
            bar.scrubbing = false
            bar.seek(Double(slider.value))
        }
        @objc func cancelled() { bar.scrubbing = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WaveformControl {
        let slider = WaveformControl()
        slider.isOpaque = false
        slider.minimumTrackTintColor = .clear
        slider.maximumTrackTintColor = .clear
        let marker = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 30)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 2, y: 0, width: 4, height: 30), cornerRadius: 2).fill()
        }.withRenderingMode(.alwaysTemplate)
        slider.setThumbImage(marker, for: .normal)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended), for: [.touchUpInside, .touchUpOutside])
        slider.addTarget(context.coordinator, action: #selector(Coordinator.cancelled), for: .touchCancel)
        slider.accessibilityLabel = String(localized: "Позиция воспроизведения")
        return slider
    }
    func updateUIView(_ slider: WaveformControl, context: Context) {
        context.coordinator.bar = self
        slider.tintColor = UIColor(Theme.accent)
        slider.amplitudes = amplitudes
        slider.accessibilityIdentifier = amplitudes.isEmpty ? "player.seek" : "player.waveform"
        slider.maximumValue = Float(max(1, duration))
        if !slider.isTracking { slider.value = Float(scrubbing ? position : elapsed) }
        slider.accessibilityValue = timeLabel(Double(slider.value))
        slider.setNeedsDisplay()
    }
}

enum PlayerAlbumDestination {
    case server(Album)
    case device(DeviceAlbum)
}

struct PlayerView: View {
    var onClose: () -> Void
    var openAlbum: ((PlayerAlbumDestination) -> Void)? = nil
    var openSourcePlaylist: (() -> Void)? = nil
    @AppStorage("appearance.playerRecord") private var usesRecord = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var stageRouteHeight: CGFloat = StageToolMetrics.minimumHeight
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One sheet at a time: Mac Catalyst drops input when several .sheet modifiers sit on one view.
    enum Modal: String, Identifiable { case queue, lyrics, playlist, information, playback, actions; var id: String { rawValue } }
    @State private var modal: Modal?
    @State private var panelQueue = false
    @State private var scrubbing = false
    @State private var position: Double = 0
    @State private var waveform: (url: URL, amplitudes: [Float])?
    @State private var starred = false
    @State private var saving = false
    @GestureState private var stageDrag: CGSize = .zero
    private var swipeOffset: CGFloat { reduceMotion ? 0 : stageDrag.width * 0.6 }
    private var appearance: Appearance { Appearance.shared }
    private func playerDrag(onArtwork: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($stageDrag) { value, offset, _ in
                let delta = value.translation
                if delta.height > abs(delta.width) * 1.25 {
                    offset = CGSize(width: 0, height: delta.height)
                } else if onArtwork, appearance.coverSwipe, abs(delta.width) > abs(delta.height) * 1.25 {
                    offset = CGSize(width: delta.width, height: 0)
                } else { offset = .zero }
            }
            .onEnded { value in
                let delta = value.translation
                if delta.height > abs(delta.width) * 1.25,
                   delta.height > 72 || (delta.height > 32 && value.predictedEndTranslation.height > 140) {
                    onClose()
                } else if onArtwork, appearance.coverSwipe, abs(delta.width) > abs(delta.height) * 1.25 {
                    if delta.width < -80 { player.advance() } else if delta.width > 80 { player.previous() }
                }
            }
    }

    @ViewBuilder private var header: some View {
        if phone && dynamicTypeSize.isAccessibilitySize {
            headerControls.labelStyle(.iconOnly)
        } else { headerControls }
    }

    private var headerControls: some View {
        HStack {
            Button(action: onClose) {
                Label(String(localized: "Свернуть"), systemImage: "chevron.down")
                    .font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel(String(localized: "Свернуть плеер"))
            // Жест сворачивания принадлежит свободной части шапки: кнопки сохраняют нативное попадание после поворота.
            Color.clear.frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                .contentShape(Rectangle()).gesture(playerDrag(onArtwork: false)).accessibilityHidden(true)
            queueButton
        }.buttonStyle(.plain)
            .overlay(alignment: .top) {
                Capsule().fill(Theme.secondary.opacity(0.5)).frame(width: 34, height: 4)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    @ViewBuilder private func stageActions(onCommand: (() -> Void)? = nil) -> some View {
        Button(String(localized: "Пропал звук"), systemImage: "speaker.wave.2") {
            onCommand?()
            player.reportMissingSound()
        }.accessibilityIdentifier("player.restore-output")
        if let report = player.soundReport {
            Button(String(localized: "Скопировать отчёт о звуке"), systemImage: "doc.on.doc") {
                onCommand?()
                UIPasteboard.general.string = report
                player.show(String(localized: "Скопировано"))
            }.accessibilityIdentifier("player.copy-sound-report")
        }
        Button(String(localized: "Режим воспроизведения"), systemImage: "slider.horizontal.3") { modal = .playback }
        if let song = player.current {
            SongActions(songs: [song], showInformation: { _ in modal = .information },
                        addToPlaylist: Binding(get: { modal == .playlist }, set: { modal = $0 ? .playlist : nil }), onCommand: onCommand)
        }
    }

    private var moreActions: some View {
        Group {
            #if targetEnvironment(macCatalyst)
            Menu { stageActions() } label: { StageToolLabel(title: String(localized: "Ещё")) { Image(systemName: "ellipsis") } }
                .menuIndicator(.hidden)
            #else
            Button { modal = .actions } label: { StageToolLabel(title: String(localized: "Ещё")) { Image(systemName: "ellipsis") } }
            #endif
        }.accessibilityLabel(String(localized: "Действия с треком")).accessibilityIdentifier("player.more")
    }

    private func openQueue() {
        if phone { modal = .queue } else { panelQueue = true }
    }

    private var queueButton: some View {
        Button {
            if panelQueue { panelQueue = false } else { openQueue() }
        } label: {
            Label(String(localized: "Очередь"), systemImage: "list.bullet")
                .font(.subheadline.weight(.medium)).padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel(String(localized: "Очередь")).accessibilityIdentifier("player.queue")
            .accessibilityAddTraits(panelQueue || modal == .queue ? .isSelected : [])
    }

    private var localAlbum: DeviceAlbum? {
        guard let song = player.current, LocalLibrary.isLocal(song.id) else { return nil }
        return LocalLibrary.shared.album(containing: song.id, preferredID: player.deviceAlbumID)
    }

    private var albumTitle: String? {
        guard let song = player.current else { return nil }
        return LocalLibrary.isLocal(song.id) ? localAlbum?.title : song.album
    }

    private var artworkAlbumAction: (() -> Void)? {
        guard let song = player.current, let openAlbum else { return nil }
        if LocalLibrary.isLocal(song.id) {
            guard let album = localAlbum else { return nil }
            return { openAlbum(.device(album)) }
        }
        guard let id = song.albumId, !id.isEmpty else {
            // Старые ответы сервера иногда содержат только метаданные альбома.
            guard let name = song.album, !name.isEmpty else { return nil }
            let matches = library.albums.lazy.filter { album in
                album.name == name && (song.coverArt.map { $0 == album.coverArt } == true ||
                    song.artist.map { $0 == album.artist } == true)
            }.prefix(2)
            guard matches.count == 1, let album = matches.first else { return nil }
            return { openAlbum(.server(album)) }
        }
        return {
            if let album = library.albums.first(where: { $0.id == id }) {
                openAlbum(.server(album))
            } else {
                openAlbum(.server(Album(id: id, name: song.album ?? String(localized: "Альбом"), artist: song.artist, coverArt: song.coverArt)))
            }
        }
    }

    @ViewBuilder private var source: some View {
        if let playlist = player.sourcePlaylist(in: library), let openSourcePlaylist {
            Button(action: openSourcePlaylist) {
                HStack(spacing: 5) {
                    Text(String(localized: "Из плейлиста «\(playlist.name)»")).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right")
                }.font(Theme.listeningMono(.footnote, weight: .medium)).fontDesign(nil).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("player.sourcePlaylist")
        } else if let name = albumTitle, !name.isEmpty {
            if let artworkAlbumAction {
                Button(action: artworkAlbumAction) {
                    HStack(spacing: 8) { Text(name.uppercased()).lineLimit(1); Image(systemName: "arrow.up.right") }
                        .font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil)
                        .tracking(1).foregroundStyle(Theme.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("player.sourceAlbum")
            } else {
                Text(name.uppercased()).font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil)
                    .tracking(1).foregroundStyle(Theme.secondary).lineLimit(1)
            }
        }
    }

    private func stepIcon(_ name: String) -> some View {
        Image(systemName: name).font(phone ? .title3 : .title).frame(width: 44, height: 44)
            .background { Circle().strokeBorder(Theme.secondary.opacity(0.48)) }
    }

    private func transportMode(_ icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottom) {
                    if active { Circle().frame(width: 5, height: 5).padding(.bottom, 3) }
                }
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
                .contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected : []).help(label)
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: String(localized: "Повтор выключен")
        case .all: String(localized: "Повтор всей очереди")
        case .one: String(localized: "Повтор одного трека")
        }
    }

    private func artworkImage(size: CGFloat) -> some View {
        Group {
            if usesRecord {
                RecordArtwork(cover: player.current?.coverArt, size: size,
                              spinning: player.isPlaying && appearance.animateCover && !reduceMotion)
            } else {
                Cover(id: player.current?.coverArt, size: size)
                    .scaleEffect(!reduceMotion && appearance.animateCover && !player.isPlaying ? 0.96 : 1)
                    .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: player.isPlaying)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.30), radius: 16, y: 9)
        .offset(x: swipeOffset).rotationEffect(.degrees(Double(swipeOffset) / 40))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: swipeOffset == 0)
    }

    @ViewBuilder private func artwork(size: CGFloat) -> some View {
        if let artworkAlbumAction {
            Button(action: artworkAlbumAction) {
                artworkImage(size: size).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Открыть альбом"))
                .accessibilityValue(albumTitle ?? "")
                .accessibilityIdentifier("player.openArtworkAlbum")
                .highPriorityGesture(playerDrag(onArtwork: true))
        } else {
            artworkImage(size: size).contentShape(Rectangle())
                .gesture(playerDrag(onArtwork: true)).accessibilityHidden(true)
        }
    }

    private var artworkMode: some View {
        HStack(spacing: 2) {
            artworkChoice(String(localized: "Пластинка"), record: true)
            artworkChoice(String(localized: "Обложка"), record: false)
        }
        .padding(3).background(Theme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.secondary.opacity(0.32)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.artworkMode")
    }

    private func artworkChoice(_ title: String, record: Bool) -> some View {
        let selected = usesRecord == record
        return Button { usesRecord = record } label: {
            Text(title).font(Theme.listeningMono(.footnote, weight: .medium)).fontDesign(nil)
                .foregroundStyle(selected ? Theme.primary : Theme.secondary)
                .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                .background { if selected { RoundedRectangle(cornerRadius: 4).fill(Theme.raised) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(record ? "player.record" : "player.cover")
    }

    @ViewBuilder private func listeningControls(compact: Bool) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                if !compact { source }
                Text(player.current?.title ?? String(localized: "Ничего не играет")).font(Theme.listeningDisplay(compact ? 26 : phone ? 36 : 44)).fontDesign(nil).tracking(-1.8)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : compact ? 1 : 2)
                    .accessibilityIdentifier("player.title")
                Text(player.current?.artist ?? "").font(phone ? .body : .title3).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if let song = player.current, library.canStar(song) {
                let marked = LocalLibrary.isLocal(song.id) ? library.isStarred(song) : starred
                Button {
                    saving = true
                    Task {
                        do {
                            try await library.setStarred(song, !marked)
                            starred = !marked
                            let value = starred ? "local" : nil
                            player.updateSong(id: song.id) { $0.starred = value }
                        } catch { player.error = LibraryStore.message(error) }
                        saving = false
                    }
                } label: { Image(systemName: marked ? "heart.fill" : "heart") .font(.title3).frame(width: 44, height: 44)
                        .foregroundStyle(marked ? Theme.accent : Theme.primary)
                        .background { Circle().strokeBorder(Theme.secondary.opacity(0.55)) } }
                    .disabled(saving).accessibilityLabel(marked ? String(localized: "Убрать из избранного") : String(localized: "В избранное"))
            }
        }
        if player.isLive {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(String(localized: "ПРЯМОЙ ЭФИР")).font(.footnote.weight(.semibold)).tracking(1.5)
                Spacer()
                Text(timeLabel(player.elapsed)).font(.footnote.monospacedDigit())
            }.foregroundStyle(Theme.secondary).frame(height: 44)
        } else {
            let samples = waveform?.url == player.waveformFile ? waveform?.amplitudes ?? [] : []
            let rail = WaveformSeekBar(amplitudes: samples, duration: player.duration, elapsed: player.elapsed,
                                scrubbing: $scrubbing, position: $position, seek: player.seek)
                    .frame(height: 44)
            let elapsed = Text(timeLabel(scrubbing ? position : player.elapsed)).accessibilityIdentifier("player.elapsed")
            let duration = Text(timeLabel(player.duration)).accessibilityIdentifier("player.duration")
            Group {
                if compact {
                    HStack(spacing: 8) { elapsed; rail; duration }
                } else {
                    VStack(spacing: 0) {
                        rail
                        HStack { elapsed; Spacer(); duration }
                    }
                }
            }.font(Theme.listeningMono(.footnote)).fontDesign(nil).foregroundStyle(Theme.secondary)
        }
        HStack(spacing: compact ? 8 : phone ? 10 : 16) {
            transportMode("shuffle", label: player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"),
                          active: player.shuffle) { player.shuffle.toggle() }
                .accessibilityIdentifier("player.shuffle")
            Button { player.previous() } label: { stepIcon("backward.end.fill") }.accessibilityLabel(String(localized: "Предыдущий трек"))
                .accessibilityIdentifier("player.previous")
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Theme.accent).frame(width: compact ? 49 : phone ? 62 : 72, height: compact ? 49 : phone ? 62 : 72)
                    if player.isBuffering { ProgressView().tint(Theme.onAccent) }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: compact ? 23 : 29)).foregroundStyle(Theme.onAccent) }
                }
            }.accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                .accessibilityIdentifier("player.toggle")
            Button { player.advance() } label: { stepIcon("forward.end.fill") }.accessibilityLabel(String(localized: "Следующий трек")).accessibilityIdentifier("player.next")
            transportMode(player.repeatMode == .one ? "repeat.1" : "repeat", label: repeatLabel,
                          active: player.repeatMode != .off) { player.cycleRepeat() }
                .accessibilityIdentifier("player.repeat")
        }.buttonStyle(.plain).padding(.vertical, compact ? 0 : 3)
        if !player.isLive, let next = player.queue.nextPosition(automatic: true) {
            Button(action: openQueue) {
                HStack(spacing: 12) {
                    Text(String(localized: "Дальше").uppercased()).font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.accent)
                    Text(player.queue.items[next].song.title).font(Theme.listeningMono(.subheadline, weight: .medium)).fontDesign(nil).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("player.upNext")
                .overlay(alignment: .top) { Divider() }
        }
    }

    private var playbackModes: some View {
        HStack(spacing: 20) {
            Button { player.shuffle.toggle() } label: {
                Label(player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"), systemImage: "shuffle")
            }.accessibilityAddTraits(player.shuffle ? .isSelected : [])
            Button { player.cycleRepeat() } label: {
                Label(repeatLabel,
                      systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
        }.font(.subheadline).frame(minHeight: 44)
    }

    private var stageLyrics: some View {
        Button { modal = .lyrics } label: {
            StageToolLabel(title: String(localized: "Текст")) { Image(systemName: "quote.bubble") }
        }.accessibilityLabel(String(localized: "Текст песни")).accessibilityIdentifier("player.lyrics")
            .disabled(player.current == nil)
    }

    private var stageSpeed: some View {
        SpeedMenu(showsCaption: true).accessibilityIdentifier("player.speed")
    }

    private var stageOutput: some View {
        StageOutputPicker().frame(minWidth: 44, maxWidth: .infinity)
            .frame(height: max(StageToolMetrics.minimumHeight, stageRouteHeight))
    }

    private var stageUtilityBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Grid(horizontalSpacing: 4, verticalSpacing: 0) {
                    GridRow { stageLyrics; stageSpeed }
                    GridRow { stageOutput; moreActions }
                }
            } else {
                HStack(spacing: 2) { stageLyrics; stageSpeed; stageOutput; moreActions }
            }
        }.buttonStyle(.plain).foregroundStyle(Theme.secondary)
    }

    /// Остаток между панелями отдаём обложке, чтобы длинное название не выталкивало кнопки за экран.
    private func flexibleArtwork(maximum: CGFloat) -> some View {
        GeometryReader { bounds in
            let side = max(0, min(maximum, bounds.size.width, bounds.size.height))
            artwork(size: side).frame(width: bounds.size.width, height: bounds.size.height)
        }.frame(minHeight: 42)
    }

    @ViewBuilder private func stageContent(size: CGSize, wide: Bool, reading: Bool) -> some View {
        let landscapePhone = phone && size.width > size.height && !reading
        if wide || landscapePhone {
            HStack(spacing: landscapePhone ? 16 : min(46, size.width * 0.04)) {
                VStack(spacing: landscapePhone ? 2 : 10) {
                    if landscapePhone { source }
                    flexibleArtwork(maximum: landscapePhone ? 240 : 510)
                    artworkMode
                }.frame(width: min(510, size.width * (landscapePhone ? 0.33 : 0.37)))
                VStack(spacing: landscapePhone ? 2 : 10) {
                    listeningControls(compact: landscapePhone)
                }.frame(maxWidth: 520)
            }.frame(maxWidth: .infinity)
        } else {
            VStack(spacing: reading ? 12 : 6) {
                if reading {
                    artwork(size: min(180, size.width * 0.40))
                } else {
                    flexibleArtwork(maximum: min(phone ? 300 : 420, size.width * 0.74))
                }
                artworkMode
                listeningControls(compact: false)
            }.frame(maxWidth: 550).frame(maxWidth: .infinity)
        }
    }

    private func playerPage(size: CGSize, wide: Bool) -> some View {
        VStack(spacing: size.height < 425 ? 2 : 6) {
            header
            ViewThatFits(in: .vertical) {
                if !dynamicTypeSize.isAccessibilitySize {
                    stageContent(size: size, wide: wide, reading: false)
                }
                ScrollView {
                    stageContent(size: size, wide: false, reading: true).padding(.vertical, 6)
                }.accessibilityIdentifier("player.readingScroll")
            }
            stageUtilityBar
        }
        .padding(.horizontal, phone ? 18 : 24).padding(.vertical, size.height < 425 ? 0 : 4)
        .frame(width: size.width, height: size.height)
        .background {
            ZStack(alignment: .top) {
                Theme.background
                switch reduceTransparency ? .solid : appearance.playerBackground {
                case .artwork:
                    if let cover = player.current?.coverArt {
                        Cover(id: cover, size: max(size.width, size.height))
                            .saturation(0.80).frame(width: size.width, height: size.height).clipped()
                            .opacity(0.58)
                            .mask(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.68), .white.opacity(0.26)],
                                                 startPoint: .top, endPoint: .bottom))
                    }
                case .blur:
                    Cover(id: player.current?.coverArt, size: max(size.width, size.height))
                        .blur(radius: 20).opacity(0.22)
                        .frame(width: size.width, height: size.height).clipped()
                        .mask(LinearGradient(colors: [.white, .white.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                case .gradient:
                    LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom)
                        .animation(.easeInOut(duration: 0.6), value: player.current?.id)
                case .solid:
                    EmptyView()
                }
            }.ignoresSafeArea().allowsHitTesting(false)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            #if targetEnvironment(macCatalyst)
            let wide = size.width >= 760 && !dynamicTypeSize.isAccessibilitySize
            #else
            let wide = !phone && size.width >= 700 && size.width > size.height && !dynamicTypeSize.isAccessibilitySize
            #endif
            let showingPanel = panelQueue
            let docked = showingPanel && wide && size.width >= 950 && size.height >= 450
            let floating = showingPanel && !docked
            let queueWidth = docked ? min(370, max(294, size.width * 0.27)) : min(size.width, 420)
            let mainWidth = docked ? size.width - queueWidth - 1 : size.width
            ZStack(alignment: .trailing) {
                playerPage(size: CGSize(width: mainWidth, height: size.height), wide: wide)
                    .frame(width: mainWidth).frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: reduceMotion ? 0 : min(110, stageDrag.height * 0.55))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: stageDrag.height == 0)
                    .disabled(floating).accessibilityHidden(floating)
                if floating {
                    Color.black.opacity(0.38).ignoresSafeArea().onTapGesture { panelQueue = false }
                        .accessibilityHidden(true)
                }
                if showingPanel {
                    HStack(spacing: 0) {
                        Divider().frame(width: 1)
                        QueueView(onClose: { panelQueue = false }).frame(width: queueWidth)
                    }.background(Theme.background)
                        .accessibilityAddTraits(floating ? .isModal : [])
                }
            }
            .modalOrPanel($modal) { which, close in
                Group {
                    switch which {
                    case .actions:
                        NavigationStack {
                            List {
                                Section { stageActions(onCommand: close) }.listRowBackground(Theme.surface)
                            }
                            .scrollContentBackground(.hidden).background(Theme.background)
                            .navigationTitle(String(localized: "Действия с треком")).navigationBarTitleDisplayMode(.inline)
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Готово"), action: close) } }
                        }.presentationDetents([.large])
                    case .queue:
                        QueueView(onClose: close).presentationDetents([.height(min(590, 188 + CGFloat(min(7, player.queue.upcoming.count)) * 56)), .large])
                            .presentationDragIndicator(.visible)
                    case .playback:
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                Text(String(localized: "Режим воспроизведения")).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil)
                                Spacer()
                                Button(String(localized: "Готово"), action: close)
                            }
                            playbackModes
                            #if !targetEnvironment(macCatalyst)
                            VolumeSlider().frame(height: 44).accessibilityLabel(String(localized: "Громкость"))
                            #endif
                            HStack {
                                Text(String(localized: "Таймер сна"))
                                Spacer()
                                SleepTimerMenu()
                            }
                        }.padding(22).presentationDetents([.height(270), .large])
                    case .lyrics: LyricsView(onClose: close)
                    case .playlist: if let song = player.current { PlaylistPicker(songs: [song], onClose: close) }
                    case .information: if let song = player.current { SongInformationView(song: song, onClose: close) }
                    }
                }.appStores(library, player, downloads)
            }
        }.foregroundStyle(Theme.primary)
            .task(id: player.waveformFile) {
                waveform = nil
                guard let url = player.waveformFile else { return }
                let worker = Task.detached(priority: .utility) { AudioEnvelope.read(url) }
                let values = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let values, url == player.waveformFile else { return }
                waveform = (url, values)
            }
            .onChange(of: player.current?.id, initial: true) { _, _ in
                scrubbing = false
                starred = player.current.map { $0.starred != nil || library.isStarred($0) } ?? false
            }
            .sensoryFeedback(.impact(weight: .light), trigger: player.isPlaying) { _, _ in appearance.haptics }
            .sensoryFeedback(.selection, trigger: player.current?.id) { _, _ in appearance.haptics }
            .alert(String(localized: "Воспроизведение"), isPresented: Binding(get: { player.error != nil && modal == nil }, set: { if !$0 { player.error = nil } })) {
                Button(String(localized: "Понятно")) { player.error = nil }
            } message: { Text(player.error ?? "") }
            .overlay(alignment: .top) { if let notice = player.notice { Toast(text: notice).padding(.top, 8) } }
            .animation(.spring(duration: 0.3), value: player.notice)
    }
}

extension View {
    /// A sheet on iOS. On Mac Catalyst a sheet shown from inside another sheet renders but never receives
    /// clicks, so there the same content slides in as a panel over the presenting view instead.
    @ViewBuilder func modalOrPanel<Item: Identifiable, Content: View>(
        _ item: Binding<Item?>, @ViewBuilder content: @escaping (Item, @escaping () -> Void) -> Content
    ) -> some View {
        #if targetEnvironment(macCatalyst)
        overlay {
            if let value = item.wrappedValue {
                content(value) { item.wrappedValue = nil }
                    .background(Theme.background)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(duration: 0.3), value: item.wrappedValue?.id)
        #else
        sheet(item: item) { value in content(value) { item.wrappedValue = nil } }
        #endif
    }
}

struct QueueView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    /// Set when the view is shown as a panel instead of a sheet (Mac), where `dismiss` would close the player.
    var onClose: (() -> Void)?
    @State private var editMode: EditMode = .inactive
    @State private var removal: (before: PlaybackQueue, after: PlaybackQueue)?
    private func close() { if let onClose { onClose() } else { dismiss() } }
    private func move(_ id: UUID, by distance: Int) {
        let upcoming = Array(player.queue.upcoming)
        guard let i = upcoming.firstIndex(where: { $0.id == id }), upcoming.indices.contains(i + distance) else { return }
        player.moveUpcoming(from: IndexSet(integer: i), to: i + distance + (distance > 0 ? 1 : 0))
    }

    private func remove(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let before = player.queue
        for id in ids { player.remove(id) }
        removal = (before, player.queue)
    }

    private func command(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private var queueHeader: some View {
        HStack(spacing: 4) {
            Text(String(localized: "Очередь")).font(Theme.listeningMono(.title2, weight: .semibold)).fontDesign(nil)
            Spacer(minLength: 0)
            Menu {
                Button(editMode.isEditing ? String(localized: "Завершить редактирование") : String(localized: "Изменить"),
                       systemImage: "pencil") { editMode = editMode.isEditing ? .inactive : .active }
                    .disabled(player.queue.upcoming.isEmpty)
                Button { player.shuffle.toggle() } label: {
                    Label(player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"), systemImage: "shuffle")
                }
                Button { player.cycleRepeat() } label: {
                    Label(player.repeatMode == .off ? String(localized: "Повтор выключен") : player.repeatMode == .one ? String(localized: "Повтор одного трека") : String(localized: "Повтор всей очереди"),
                          systemImage: player.repeatMode == .one ? "repeat.1" : "repeat")
                }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel(String(localized: "Режим воспроизведения")).accessibilityIdentifier("queue.more")
            Button(action: close) {
                Image(systemName: "xmark").frame(width: 42, height: 42)
                    .background { Circle().strokeBorder(Theme.divider) }
            }.accessibilityLabel(String(localized: "Готово")).accessibilityIdentifier("queue.close")
        }.buttonStyle(.plain).padding(.horizontal, 16)
    }

    private func currentCard(_ entry: PlaybackQueue.Entry) -> some View {
        HStack(spacing: 12) {
            Cover(id: entry.song.coverArt, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "В плеере")).font(Theme.listeningMono(.footnote, weight: .semibold)).fontDesign(nil)
                    .fontDesign(nil).foregroundStyle(Theme.accent)
                Text(entry.song.title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).lineLimit(2)
                if let artist = entry.song.artist { Text(artist).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                    .foregroundStyle(Theme.onAccent).background(Theme.accent, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                .accessibilityIdentifier("queue.toggle")
        }.padding(11).background(Theme.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.divider) }
            .songActions([entry.song]).padding(.horizontal, 16)
    }

    private func row(_ entry: PlaybackQueue.Entry) -> some View {
        HStack(spacing: 0) {
            Button { player.select(entry.id) } label: {
                HStack(spacing: 8) {
                    Cover(id: entry.song.coverArt, size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.song.title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).lineLimit(2)
                        if let artist = entry.song.artist { Text(artist).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1) }
                    }
                }.frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).songActions([entry.song])
            let first = entry.id == player.queue.upcoming.first?.id
            let last = entry.id == player.queue.upcoming.last?.id
            if editMode.isEditing {
                if player.queue.upcoming.count > 1 {
                    Menu {
                        Button(String(localized: "Выше"), systemImage: "arrow.up") { move(entry.id, by: -1) }.disabled(first)
                        Button(String(localized: "Ниже"), systemImage: "arrow.down") { move(entry.id, by: 1) }.disabled(last)
                    } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }
                        .buttonStyle(.borderless).accessibilityLabel(String(localized: "Порядок треков"))
                        .accessibilityIdentifier("queue.move.\(entry.song.id)")
                }
            } else {
                command(String(localized: "Выше"), icon: "chevron.up") { move(entry.id, by: -1) }.disabled(first)
                command(String(localized: "Ниже"), icon: "chevron.down") { move(entry.id, by: 1) }.disabled(last)
                command(String(localized: "Удалить"), icon: "minus") { remove([entry.id]) }
            }
        }.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 8))
            .listRowBackground(Color.clear).listRowSeparatorTint(Theme.divider)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            queueHeader
            if let current = player.queue.current { currentCard(current) }
            HStack {
                Text(player.queue.upcoming.isEmpty ? String(localized: "Дальше ничего нет") : String(localized: "Дальше"))
                    .font(.headline)
                Spacer()
                if !player.queue.upcoming.isEmpty {
                    Text(String(localized: "Треков: \(player.queue.upcoming.count)"))
                        .font(Theme.listeningMono(.footnote)).fontDesign(nil).foregroundStyle(Theme.secondary)
                }
            }.padding(.horizontal, 16).padding(.top, 3)
            List {
                ForEach(player.queue.upcoming) { entry in row(entry) }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    .onDelete { offsets in
                        let entries = Array(player.queue.upcoming)
                        remove(offsets.compactMap { entries.indices.contains($0) ? entries[$0].id : nil })
                    }
            }.listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.editMode, $editMode)
            if let removal, removal.after == player.queue {
                Button(String(localized: "Отменить удаление")) {
                    player.undoRemoval(previous: removal.before, expected: removal.after)
                    self.removal = nil
                }.buttonStyle(.bordered).frame(maxWidth: .infinity)
            }
        }.padding(.top, 14).padding(.bottom, 6).background(Theme.surface)
    }
}

private enum StageToolMetrics {
    #if targetEnvironment(macCatalyst)
    // Catalyst с iPad-интерфейсом масштабирует координаты до 77%: 58 pt дают 44 pt на экране Mac.
    static let minimumHeight: CGFloat = 58
    static var caption: Font { .body }
    #else
    static let minimumHeight: CGFloat = 48
    static var caption: Font { .footnote }
    #endif
}

private struct StageToolLabel<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(spacing: 2) {
            icon().font(.body.weight(.medium)).frame(minHeight: 20)
            Text(title).font(StageToolMetrics.caption).lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }.frame(minWidth: 44, maxWidth: .infinity, minHeight: StageToolMetrics.minimumHeight).contentShape(Rectangle())
    }
}

private struct StageOutputPicker: View {
    @State private var name = ""
    @State private var external = false

    private func updateRoute() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        name = outputs.map(\.portName).joined(separator: ", ")
        external = outputs.contains { $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver }
    }

    var body: some View {
        StageToolLabel(title: String(localized: "Вывод")) {
            Image(systemName: "airplayaudio").foregroundStyle(external ? Theme.accent : Theme.secondary)
        }.accessibilityHidden(true)
            .overlay { RoutePicker(customLabel: true, routeName: name) }
            .onAppear(perform: updateRoute)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: RunLoop.main)) { _ in updateRoute() }
    }
}

/// Скорость для аудиокниг и длинных миксов: 0,5–2×, голос не становится «мультяшным».
struct SpeedMenu: View {
    var showsCaption = false
    @Environment(PlayerStore.self) private var player
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    private func label(_ value: Float) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
    var body: some View {
        Menu {
            ForEach(Self.speeds, id: \.self) { value in
                Button { player.setSpeed(value) } label: {
                    if value == player.speedValue { Label(label(value), systemImage: "checkmark") } else { Text(label(value)) }
                }
            }
        } label: {
            if showsCaption {
                StageToolLabel(title: String(localized: "Скорость")) {
                    Text(label(player.speedValue)).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                }
            } else {
                Text(label(player.speedValue)).font(.caption.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 44, minHeight: 44)
            }
        }.menuIndicator(.hidden).foregroundStyle(player.speedValue == 1 ? Theme.secondary : Theme.accent)
            .accessibilityLabel(String(localized: "Скорость воспроизведения")).accessibilityValue(label(player.speedValue))
    }
}

struct SleepTimerMenu: View {
    @Environment(PlayerStore.self) private var player
    var body: some View {
        Menu {
            if player.sleepDeadline != nil || player.sleepAtTrackEnd {
                Button(String(localized: "Выключить таймер"), role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
            Button(String(localized: "В конце трека")) { player.setSleepTimer(minutes: 0) }
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                Button(String(localized: "\(minutes) мин")) { player.setSleepTimer(minutes: minutes) }
            }
        } label: {
            let active = player.sleepDeadline != nil || player.sleepAtTrackEnd
            Group {
                if let deadline = player.sleepDeadline {
                    Text(timerInterval: Date()...deadline, countsDown: true).font(.caption.monospacedDigit()).frame(minWidth: 44, minHeight: 44)
                } else {
                    Image(systemName: active ? "moon.zzz.fill" : "moon.zzz").frame(width: 44, height: 44)
                }
            }.foregroundStyle(active ? Theme.accent : Theme.secondary)
        }.accessibilityLabel(String(localized: "Таймер сна"))
    }
}
