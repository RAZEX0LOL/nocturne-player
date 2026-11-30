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
                            Text(song.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.primary).lineLimit(1)
                            Text(song.artist ?? "").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(String(localized: "Открыть плеер: \(song.title)"))
                    .accessibilityIdentifier("player.open")
                Button { player.toggle() } label: {
                    if player.isBuffering { ProgressView().frame(width: 44, height: 44) }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44) }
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

private struct RecordArtwork: View {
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
                context.stroke(grooves, with: .color(.white.opacity(0.09)), lineWidth: 0.55)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !spinning)) { tick in
                let seconds = played + (start.map { max(0, tick.date.timeIntervalSince($0)) } ?? 0)
                Cover(id: cover, size: size * 0.48).clipShape(Circle())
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
        guard !amplitudes.isEmpty, let context = UIGraphicsGetCurrentContext() else { return }
        let track = trackRect(forBounds: bounds)
        let first = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
        let last = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
        let step = (last - first) / CGFloat(amplitudes.count)
        let played = CGFloat(value / max(maximumValue, .leastNonzeroMagnitude))
        let inactive = UIColor(Theme.secondary).withAlphaComponent(0.55)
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
        slider.accessibilityIdentifier = "player.waveform"
        return slider
    }
    func updateUIView(_ slider: WaveformControl, context: Context) {
        context.coordinator.bar = self
        slider.tintColor = UIColor(Theme.accent)
        slider.amplitudes = amplitudes
        slider.maximumValue = Float(max(1, duration))
        if !slider.isTracking { slider.value = Float(scrubbing ? position : elapsed) }
        slider.accessibilityValue = timeLabel(Double(slider.value))
        slider.setNeedsDisplay()
    }
}

struct PlayerView: View {
    var openSourcePlaylist: (() -> Void)? = nil
    @AppStorage("appearance.playerRecord") private var usesRecord = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var sideQueue = false
    /// One sheet at a time: Mac Catalyst drops input when several .sheet modifiers sit on one view.
    enum Modal: String, Identifiable { case queue, lyrics, playlist, information; var id: String { rawValue } }
    @State private var modal: Modal?
    @State private var scrubbing = false
    @State private var position: Double = 0
    @State private var waveform: (url: URL, amplitudes: [Float])?
    @State private var starred = false
    @State private var saving = false
    @State private var swipeOffset: CGFloat = 0
    private var appearance: Appearance { Appearance.shared }
    // Назначенный всей оболочке системный дизайн заменяет пользовательскую гарнитуру.
    private var textDesign: Font.Design? { phone ? nil : (appearance.roundedFont ? .rounded : .default) }
    // Height taken by everything except the cover; scales with Dynamic Type so the layout still fits.
    /// Height of everything except the cover, measured from the laid-out content
    /// (so new controls, Dynamic Type or live mode never push the screen into scrolling).
    @State private var reservedHeight: CGFloat = 470
    /// Free space the flexible gap above the bottom row currently takes.
    @State private var slack: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    /// Both measurements can arrive in any order, so recompute from the latest pair.
    private func updateReserved(cover: CGFloat) {
        guard contentHeight > 0 else { return }
        let other = (contentHeight - cover - slack).rounded(.up)
        if abs(other - reservedHeight) > 0.5 { reservedHeight = other }
    }

    private func coverSize(in geometry: GeometryProxy) -> CGFloat {
        if phone {
            // На узких экранах оставляем место для названия в две строки и транспорта.
            let heightFraction: CGFloat = dynamicTypeSize.isAccessibilitySize ? 0.20 : 0.32
            return min(300, geometry.size.width * 0.70, max(132, geometry.size.height * heightFraction))
        }
        let byWidth = min(geometry.size.width - 56, 370)
        return max(140, min(byWidth, geometry.size.height - reservedHeight))
    }

    /// Horizontal swipe on the cover: left = next track, right = previous.
    private var coverSwipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if !reduceMotion { swipeOffset = value.translation.width * 0.6 }
            }
            .onEnded { value in
                let width = value.translation.width
                if abs(width) > abs(value.translation.height) {
                    if width < -80 { player.advance() } else if width > 80 { player.previous() }
                }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.35)) { swipeOffset = 0 }
            }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44)
            }.accessibilityLabel(String(localized: "Свернуть плеер"))
            Spacer(minLength: 0)
            if phone {
                queueButton
            } else {
                VStack(spacing: 4) {
                    Text(String(localized: "СЕЙЧАС ИГРАЕТ")).font(.system(size: 11, weight: .semibold)).tracking(2)
                    Text(player.current?.album ?? String(localized: "Твоя музыка")).font(.caption).lineLimit(1)
                }.foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }
            Button { modal = .information } label: { Image(systemName: "info.circle").frame(width: 44, height: 44) }
                .accessibilityLabel(String(localized: "Информация о треке")).accessibilityIdentifier("player.information")
            Menu {
                if let song = player.current {
                    SongActions(songs: [song], showInformation: { _ in modal = .information },
                                addToPlaylist: Binding(get: { modal == .playlist }, set: { modal = $0 ? .playlist : nil }))
                }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel(String(localized: "Действия с треком")).disabled(player.current == nil)
        }.buttonStyle(.plain)
    }

    private var queueButton: some View {
        Button {
            if phone || sizeClass != .regular { modal = .queue } else { sideQueue.toggle() }
        } label: {
            if phone {
                Label(String(localized: "Очередь"), systemImage: "list.bullet")
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
            } else { Image(systemName: "list.bullet").frame(width: 44, height: 44) }
        }.accessibilityLabel(String(localized: "Очередь")).accessibilityIdentifier("player.queue")
    }

    @ViewBuilder private var source: some View {
        if let playlist = player.sourcePlaylist(in: library), let openSourcePlaylist {
            Button(action: openSourcePlaylist) {
                HStack(spacing: 5) {
                    Text(String(localized: "Из плейлиста «\(playlist.name)»")).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right")
                }.font(Theme.listeningMono(.caption, weight: .medium)).fontDesign(nil).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("player.sourcePlaylist")
        } else if phone, let album = player.current?.album, !album.isEmpty {
            Text(album).font(Theme.listeningMono(.caption, weight: .medium)).fontDesign(nil)
                .foregroundStyle(Theme.secondary).lineLimit(1)
        }
    }

    private func stepIcon(_ name: String) -> some View {
        Image(systemName: name).font(phone ? .title3 : .title).frame(width: 44, height: 44)
            .background { if phone { Circle().strokeBorder(Theme.secondary.opacity(0.48)) } }
    }

    private func artwork(size: CGFloat) -> some View {
        Group {
            if phone, usesRecord {
                RecordArtwork(cover: player.current?.coverArt, size: size,
                              spinning: player.isPlaying && appearance.animateCover && !reduceMotion)
            } else {
                Cover(id: player.current?.coverArt, size: size)
                    .scaleEffect(!reduceMotion && appearance.animateCover && !player.isPlaying ? (phone ? 0.96 : 0.86) : 1)
                    .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: player.isPlaying)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.30), radius: 16, y: 9)
        .offset(x: swipeOffset).rotationEffect(.degrees(Double(swipeOffset) / 40))
        .onTapGesture { modal = .lyrics }
        .gesture(coverSwipe, including: appearance.coverSwipe ? .all : .none)
        .accessibilityHidden(true)
    }

    private var artworkMode: some View {
        HStack(spacing: 2) {
            artworkChoice(String(localized: "Пластинка"), record: true)
            artworkChoice(String(localized: "Обложка"), record: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.artworkMode")
    }

    private func artworkChoice(_ title: String, record: Bool) -> some View {
        let selected = usesRecord == record
        return Button { usesRecord = record } label: {
            Text(title).font(Theme.listeningMono(.caption, weight: .medium)).fontDesign(nil)
                .foregroundStyle(selected ? Theme.primary : Theme.secondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background { if selected { Capsule().fill(Theme.raised) } }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(record ? "player.record" : "player.cover")
    }

    @ViewBuilder private var listeningControls: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                source
                Text(player.current?.title ?? String(localized: "Ничего не играет")).font(phone ? Theme.listeningMono(.title, weight: .semibold) : .title2.bold()).fontDesign(textDesign)
                    .lineLimit(phone ? (dynamicTypeSize.isAccessibilitySize ? nil : 3) : 2)
                    .accessibilityIdentifier("player.title")
                Text(player.current?.artist ?? "").font(phone ? .body : .title3).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if let song = player.current, library.canStar(song) {
                Button {
                    saving = true
                    Task {
                        do {
                            try await library.setStarred(song, !starred)
                            starred.toggle()
                            let value = starred ? "local" : nil
                            player.updateSong(id: song.id) { $0.starred = value }
                        } catch { player.error = LibraryStore.message(error) }
                        saving = false
                    }
                } label: { Image(systemName: starred ? "heart.fill" : "heart").font(.title2).frame(width: 44, height: 44).foregroundStyle(Theme.accent) }
                    .disabled(saving).accessibilityLabel(starred ? String(localized: "Убрать из избранного") : String(localized: "В избранное"))
            }
        }
        if player.isLive {
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(String(localized: "ПРЯМОЙ ЭФИР")).font(.caption.weight(.semibold)).tracking(1.5)
                Spacer()
                Text(timeLabel(player.elapsed)).font(.caption.monospacedDigit())
            }.foregroundStyle(Theme.secondary).frame(height: 44)
        } else {
            VStack(spacing: 0) {
                if phone, let waveform, waveform.url == player.waveformFile {
                    WaveformSeekBar(amplitudes: waveform.amplitudes, duration: player.duration, elapsed: player.elapsed,
                                    scrubbing: $scrubbing, position: $position, seek: player.seek)
                        .frame(height: 44)
                } else {
                    Slider(value: Binding(get: { scrubbing ? position : min(player.elapsed, max(player.duration, 1)) },
                                          set: { position = $0 }), in: 0...max(player.duration, 1)) { editing in
                        if editing { position = player.elapsed }
                        scrubbing = editing
                        if !editing { player.seek(position) }
                    }.accessibilityLabel(String(localized: "Позиция воспроизведения"))
                }
                HStack {
                    Text(timeLabel(scrubbing ? position : player.elapsed)).accessibilityIdentifier("player.elapsed")
                    Spacer()
                    Text("−" + timeLabel(max(0, player.duration - (scrubbing ? position : player.elapsed))))
                }.font(phone ? Theme.listeningMono(.caption) : .caption.monospacedDigit()).fontDesign(textDesign).foregroundStyle(Theme.secondary)
            }
        }
        HStack {
            Button { player.shuffle.toggle() } label: { Image(systemName: player.shuffle ? "shuffle.circle.fill" : "shuffle").frame(width: 44, height: 44).foregroundStyle(player.shuffle ? Theme.accent : Theme.primary) }
                .accessibilityLabel(player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"))
                .accessibilityAddTraits(player.shuffle ? .isSelected : [])
            Spacer()
            Button { player.previous() } label: { stepIcon("backward.end.fill") }.accessibilityLabel(String(localized: "Предыдущий трек"))
            Spacer()
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Theme.accent).frame(width: phone ? 64 : 72, height: phone ? 64 : 72)
                    if player.isBuffering { ProgressView().tint(Theme.onAccent) }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 29)).foregroundStyle(Theme.onAccent) }
                }
            }.accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                .accessibilityIdentifier("player.toggle")
            Spacer()
            Button { player.advance() } label: { stepIcon("forward.end.fill") }.accessibilityLabel(String(localized: "Следующий трек")).accessibilityIdentifier("player.next")
            Spacer()
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : player.repeatMode == .all ? "repeat.circle.fill" : "repeat").frame(width: 44, height: 44).foregroundStyle(player.repeatMode == .off ? Theme.primary : Theme.accent)
            }.accessibilityLabel(player.repeatMode == .off ? String(localized: "Повтор выключен") : player.repeatMode == .one ? String(localized: "Повтор одного трека") : String(localized: "Повтор всей очереди"))
        }.buttonStyle(.plain)
        if phone, !player.isLive, let next = player.queue.nextPosition(automatic: true) {
            Button { modal = .queue } label: {
                HStack(spacing: 12) {
                    Text(String(localized: "Далее")).font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.accent)
                    Text(player.queue.items[next].song.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("player.upNext")
                .overlay(alignment: .top) { Divider() }
        }
    }

    private var utilities: some View {
        HStack {
            Button { modal = .lyrics } label: { Image(systemName: "quote.bubble").frame(width: 44, height: 44) }
                .accessibilityLabel(String(localized: "Текст песни"))
            Spacer()
            SpeedMenu()
            SleepTimerMenu()
            Spacer()
            RoutePicker().frame(width: 44, height: 44).accessibilityLabel(String(localized: "Выбрать аудиоустройство"))
            if !phone {
                Spacer()
                queueButton
            }
        }.font(.title3).foregroundStyle(Theme.secondary)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: phone ? 8 : 16) {
                    header
                    if phone, geometry.size.width > geometry.size.height, !dynamicTypeSize.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 26) {
                            VStack(spacing: 2) {
                                artwork(size: min(geometry.size.width * 0.26, geometry.size.height * 0.48))
                                artworkMode
                                VolumeSlider().frame(height: 30).accessibilityLabel(String(localized: "Громкость"))
                                utilities
                            }.frame(width: geometry.size.width * 0.32)
                            VStack(spacing: 8) { listeningControls }
                        }
                    } else {
                        artwork(size: coverSize(in: geometry))
                        if phone { artworkMode }
                        listeningControls
                        VolumeSlider().frame(height: 30).accessibilityLabel(String(localized: "Громкость"))
                        if !phone {
                            Color.clear.frame(maxHeight: .infinity)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                    slack = $0
                                    updateReserved(cover: coverSize(in: geometry))
                                }
                        }
                        utilities
                    }
                }.padding(.horizontal, phone ? 22 : 28).padding(.top, phone ? 8 : 34).padding(.bottom, 12)
                    // Natural height before the min-height frame; the cover is subtracted, the rest is what it must leave room for.
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        guard !phone else { return }
                        contentHeight = height
                        updateReserved(cover: coverSize(in: geometry))
                    }
                    .frame(minHeight: geometry.size.height, alignment: .top)
            }.scrollBounceBehavior(.basedOnSize).background {
                ZStack(alignment: .top) {
                    Theme.background
                    switch reduceTransparency ? .solid : appearance.playerBackground {
                    case .blur:
                        if phone {
                            Cover(id: player.current?.coverArt, size: max(geometry.size.width, geometry.size.height))
                                .blur(radius: 20).opacity(0.22)
                                .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                                .mask(LinearGradient(colors: [.white, .white.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                        } else {
                            Cover(id: player.current?.coverArt, size: geometry.size.width).blur(radius: 90).opacity(0.35)
                        }
                    case .gradient:
                        LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom)
                            .animation(.easeInOut(duration: 0.6), value: player.current?.id)
                    case .solid:
                        EmptyView()
                    }
                }.ignoresSafeArea().allowsHitTesting(false)
            }
        }.foregroundStyle(Theme.primary)
            .task(id: phone ? player.waveformFile : nil) {
                waveform = nil
                guard phone, let url = player.waveformFile else { return }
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
            .inspector(isPresented: $sideQueue) {
                QueueView(onClose: { sideQueue = false }).appStores(library, player, downloads)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
            }
            .modalOrPanel($modal) { which, close in
                Group {
                    switch which {
                    case .queue:
                        if phone {
                            QueueView(onClose: close).presentationDetents([.fraction(0.78), .large])
                                .presentationDragIndicator(.visible)
                        } else { QueueView(onClose: close) }
                    case .lyrics: LyricsView(onClose: close)
                    case .playlist: if let song = player.current { PlaylistPicker(songs: [song], onClose: close) }
                    case .information: if let song = player.current { SongInformationView(song: song, onClose: close) }
                    }
                }.appStores(library, player, downloads)
            }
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
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private func close() { if let onClose { onClose() } else { dismiss() } }
    private func move(_ id: UUID, by distance: Int) {
        let upcoming = Array(player.queue.upcoming)
        guard let i = upcoming.firstIndex(where: { $0.id == id }), upcoming.indices.contains(i + distance) else { return }
        player.moveUpcoming(from: IndexSet(integer: i), to: i + distance + (distance > 0 ? 1 : 0))
    }

    var body: some View {
        NavigationStack {
            List {
                if let entry = player.queue.current {
                    if phone {
                        Section {
                            HStack(spacing: 12) {
                                Cover(id: entry.song.coverArt, size: 52)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(String(localized: "Сейчас играет"))
                                        .font(Theme.listeningMono(.caption2, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.accent)
                                    Text(entry.song.title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).lineLimit(2)
                                    if let artist = entry.song.artist { Text(artist).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Button { player.toggle() } label: {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .frame(width: 44, height: 44).foregroundStyle(Theme.onAccent)
                                        .background(Theme.accent, in: Circle())
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(player.isPlaying ? String(localized: "Пауза") : String(localized: "Воспроизвести"))
                                    .accessibilityIdentifier("queue.toggle")
                            }.padding(12).background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius(14)))
                                .songActions([entry.song])
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                    } else {
                        Section(String(localized: "Сейчас играет")) { SongRow(song: entry.song) {}.listRowBackground(Theme.raised) }
                    }
                }
                Section {
                    ForEach(player.queue.upcoming) { entry in
                        HStack {
                            SongRow(song: entry.song, isCurrent: false) { player.select(entry.id) }
                                .accessibilityActions {
                                    if entry.id != player.queue.upcoming.first?.id {
                                        Button(String(localized: "Выше")) { move(entry.id, by: -1) }
                                    }
                                    if entry.id != player.queue.upcoming.last?.id {
                                        Button(String(localized: "Ниже")) { move(entry.id, by: 1) }
                                    }
                                }
                            if editMode.isEditing && player.queue.upcoming.count > 1 {
                                Menu {
                                    Button(String(localized: "Выше"), systemImage: "arrow.up") { move(entry.id, by: -1) }
                                        .disabled(entry.id == player.queue.upcoming.first?.id)
                                    Button(String(localized: "Ниже"), systemImage: "arrow.down") { move(entry.id, by: 1) }
                                        .disabled(entry.id == player.queue.upcoming.last?.id)
                                } label: { Image(systemName: "arrow.up.arrow.down") }
                                    .buttonStyle(.borderless).accessibilityLabel(String(localized: "Порядок треков"))
                                    .accessibilityIdentifier("queue.move.\(entry.song.id)")
                            }
                        }.listRowBackground(Theme.surface).listRowSeparatorTint(Theme.divider)
                    }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    .onDelete { offsets in
                        let upcoming = Array(player.queue.upcoming)
                        let before = player.queue
                        for index in offsets { player.remove(upcoming[index].id) }
                        removal = (before, player.queue)
                    }
                } header: {
                    HStack {
                        Text(player.queue.upcoming.isEmpty ? String(localized: "Дальше ничего нет") : String(localized: "Далее"))
                        if phone, !player.queue.upcoming.isEmpty {
                            Spacer()
                            Text(player.queue.upcoming.count, format: .number).monospacedDigit()
                        }
                    }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
            .environment(\.editMode, $editMode)
            .safeAreaInset(edge: .bottom) {
                if let removal, removal.after == player.queue {
                    Button(String(localized: "Отменить удаление")) {
                        player.undoRemoval(previous: removal.before, expected: removal.after)
                        self.removal = nil
                    }.buttonStyle(.bordered).padding(6)
                }
            }
            .navigationTitle(String(localized: "Очередь")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { player.shuffle.toggle() } label: {
                            Label(player.shuffle ? String(localized: "Выключить перемешивание") : String(localized: "Перемешивать"),
                                  systemImage: player.shuffle ? "shuffle.circle.fill" : "shuffle")
                        }
                        Button { player.cycleRepeat() } label: {
                            Label(player.repeatMode == .off ? String(localized: "Повтор выключен") : player.repeatMode == .one ? String(localized: "Повтор одного трека") : String(localized: "Повтор всей очереди"),
                                  systemImage: player.repeatMode == .one ? "repeat.1" : player.repeatMode == .all ? "repeat.circle.fill" : "repeat")
                        }
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel(String(localized: "Режим воспроизведения"))
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { editMode = editMode.isEditing ? .inactive : .active } label: {
                        Image(systemName: editMode.isEditing ? "checkmark.circle.fill" : "pencil")
                    }.accessibilityLabel(editMode.isEditing ? String(localized: "Завершить редактирование") : String(localized: "Изменить"))
                        .disabled(player.queue.upcoming.isEmpty)
                    Button(String(localized: "Готово")) { close() }.accessibilityIdentifier("queue.close")
                }
            }
        }
    }
}

/// Скорость для аудиокниг и длинных миксов: 0,5–2×, голос не становится «мультяшным».
struct SpeedMenu: View {
    @Environment(PlayerStore.self) private var player
    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    private func label(_ value: Float) -> String {
        (value == value.rounded() ? String(Int(value)) : String(format: "%g", value).replacingOccurrences(of: ".", with: ",")) + "×"
    }
    var body: some View {
        Menu {
            ForEach(Self.speeds, id: \.self) { value in
                Button { player.setSpeed(value) } label: {
                    if value == player.speedValue { Label(label(value), systemImage: "checkmark") } else { Text(label(value)) }
                }
            }
        } label: {
            Text(label(player.speedValue)).font(.caption.weight(.semibold).monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(player.speedValue == 1 ? Theme.secondary : Theme.accent)
        }.accessibilityLabel(String(localized: "Скорость воспроизведения"))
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
