import SwiftUI

struct LyricsView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title2) private var lyricSize: CGFloat = 23
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lyrics: StructuredLyrics?
    @State private var state = LoadState.loading
    private enum LoadState { case loading, loaded, empty, failed }
    /// Set when shown as a panel instead of a sheet (Mac), where `dismiss` would close the player.
    var onClose: (() -> Void)?
    private func close() { if let onClose { onClose() } else { dismiss() } }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .loading: ProgressView()
                case .empty:
                    ContentUnavailableView {
                        Label(String(localized: "Текста нет"), systemImage: "quote.bubble")
                    } description: {
                        Text(String(localized: "Navidrome не нашёл текст для этого трека."))
                    } actions: {
                        // LRCLIB is off — offer it right here instead of hiding it in settings.
                        if !UserDefaults.standard.bool(forKey: PlaybackSettings.lrclibKey) {
                            Text(String(localized: "Можно поискать в открытой базе lrclib.net — туда уйдут название и исполнитель."))
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button(String(localized: "Искать в LRCLIB")) {
                                UserDefaults.standard.set(true, forKey: PlaybackSettings.lrclibKey)
                                Task { await load() }
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                case .failed: ContentUnavailableView(String(localized: "Не удалось загрузить текст"), systemImage: "exclamationmark.triangle")
                case .loaded: content
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    Theme.background
                    Cover(id: player.current?.coverArt, size: 600).blur(radius: 80).opacity(0.3)
                }.ignoresSafeArea()
            }
            .navigationTitle(player.current?.title ?? String(localized: "Текст")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { Appearance.shared.lyricsScale = max(0.8, Appearance.shared.lyricsScale - 0.1) } label: { Image(systemName: "textformat.size.smaller") }
                        .accessibilityLabel(String(localized: "Уменьшить текст"))
                    Button { Appearance.shared.lyricsScale = min(1.6, Appearance.shared.lyricsScale + 0.1) } label: { Image(systemName: "textformat.size.larger") }
                        .accessibilityLabel(String(localized: "Увеличить текст"))
                }
                ToolbarItem(placement: .topBarTrailing) { Button(String(localized: "Готово")) { close() } }
            }
        }
        .task(id: player.current?.id) { await load() }
    }

    @ViewBuilder private var content: some View {
        let lines = lyrics?.line ?? []
        let synced = lyrics?.synced == true && lines.contains { $0.start != nil }
        let active = synced ? activeLine(in: lines) : nil
        ScrollViewReader { proxy in
            ScrollView {
                let centered = Appearance.shared.lyricsCentered
                VStack(alignment: centered ? .center : .leading, spacing: 12) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line.value.isEmpty ? " " : line.value)
                            .font(.system(size: lyricSize * Appearance.shared.lyricsScale, weight: index == active ? .semibold : .medium))
                            .lineSpacing(4)
                            .foregroundStyle(!synced || index == active ? Theme.primary : Theme.secondary)
                            .multilineTextAlignment(centered ? .center : .leading)
                            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
                            .accessibilityIdentifier("lyrics.line."+String(index))
                            .id(index)
                            .onTapGesture { if synced, let start = line.start { player.seek(Double(start) / 1000) } }
                    }
                }.frame(maxWidth: 660).padding(.horizontal, 22).padding(.vertical, synced ? 100 : 24)
                    .frame(maxWidth: .infinity)
            }
            .onChange(of: active, initial: true) { _, index in
                guard let index else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func activeLine(in lines: [LyricLine]) -> Int? {
        let now = Int(player.elapsed * 1000)
        return lines.lastIndex { ($0.start ?? .max) <= now }
    }

    private func load() async {
        lyrics = nil
        state = .loading
        guard let song = player.current, let client = library.client else { state = .empty; return }
        let lrclib = UserDefaults.standard.bool(forKey: PlaybackSettings.lrclibKey)
        var result: StructuredLyrics?
        do {
            result = try await client.lyrics(for: song)
        } catch {
            guard !Task.isCancelled else { return }
            guard lrclib else { state = .failed; return }
        }
        guard !Task.isCancelled else { return }
        if result == nil, lrclib { result = await LrclibClient().lyrics(for: song) }
        guard !Task.isCancelled, player.current?.id == song.id else { return }
        lyrics = result
        state = result == nil ? .empty : .loaded
    }
}
