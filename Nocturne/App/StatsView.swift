import Charts
import SwiftUI

struct StatsView: View {
    private enum Period: CaseIterable {
        case week, month, all
        var title: String {
            switch self {
            case .week: String(localized: "Неделя")
            case .month: String(localized: "Месяц")
            case .all: String(localized: "Всё время")
            }
        }
    }

    private var stats: StatsStore { StatsStore.shared }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var period = Period.month
    @State private var confirmClear = false

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = switch period {
        case .week: calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .month: calendar.dateInterval(of: .month, for: today)?.start ?? today
        case .all: stats.plays.map(\.date).min() ?? today
        }
        let plays = stats.plays(since: start)
        let counted = plays.filter { $0.counted != false }
        List {
            if let year = ListeningYearSeason.shared.hintYear {
                Section { ListeningYearLink(year: year) }.listRowBackground(Theme.surface)
            }
            Section {
                Picker(String(localized: "Период"), selection: $period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).accessibilityIdentifier("stats.period")
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    tile(String(localized: "Время прослушивания"), hours(plays))
                    tile(String(localized: "Прослушивания"), counted.count.formatted())
                }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 0))
            }.listRowBackground(Theme.surface)
            if plays.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.bar").font(.largeTitle).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                    Text(String(localized: "Пока нет прослушиваний")).font(.headline).foregroundStyle(Theme.primary)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical, 30).listRowBackground(Color.clear)
            } else {
                Section {
                    activity(plays, since: start, today: today, calendar: calendar)
                } header: { heading(String(localized: "Время прослушивания")) }
                .listRowBackground(Theme.surface)
                ranking(String(localized: "Исполнители"), stats.top(\.artist, in: counted))
                ranking(String(localized: "Треки"), stats.top(\.title, in: counted))
            }
            Section {
                if stats.hasHistory {
                    Button(String(localized: "Очистить статистику"), role: .destructive) { confirmClear = true }
                }
            } footer: {
                if plays.contains(where: { $0.counted == nil }) {
                    Text(String(localized: "Для ранних прослушиваний использована длительность записи."))
                }
                Text(String(localized: "Статистика хранится только на этом устройстве. Прослушивание засчитывается после половины трека или 4 минут."))
            }.listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle(String(localized: "Статистика")).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(String(localized: "Очистить статистику?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(String(localized: "Очистить"), role: .destructive) { stats.clear() }
        }
    }

    private func activity(_ plays: [StatsStore.Play], since start: Date, today: Date, calendar: Calendar) -> some View {
        let months = calendar.dateComponents([.month], from: start, to: today).month ?? 0
        let unit: Calendar.Component = period == .all && months >= 24 ? .year : (period == .all && months > 0 ? .month : .day)
        let unitStart = calendar.dateInterval(of: unit, for: start)?.start ?? start
        let count = max(0, calendar.dateComponents([unit], from: unitStart, to: today).value(for: unit) ?? 0)
        let minutes = plays.reduce(into: [Date: Double]()) { totals, play in
            if let date = calendar.dateInterval(of: unit, for: play.date)?.start {
                totals[date, default: 0] += play.seconds / 60
            }
        }
        let dates = (0...count).compactMap { calendar.date(byAdding: unit, value: $0, to: unitStart) }
        let step = max(1, (dates.count + 4) / 5)
        let ticks = dates.enumerated().compactMap { $0.offset.isMultiple(of: step) ? $0.element : nil }
        return Chart(dates, id: \.self) { day in
            BarMark(x: .value(String(localized: "Период"), day, unit: unit),
                    y: .value(String(localized: "Минуты"), minutes[day, default: 0]))
                .foregroundStyle(Theme.accent).cornerRadius(3)
        }.chartXAxis {
            AxisMarks(values: ticks) {
                AxisTick()
                switch unit {
                case .year: AxisValueLabel(format: .dateTime.year())
                case .month:
                    if months >= 12 { AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)) }
                    else { AxisValueLabel(format: .dateTime.month(.abbreviated)) }
                default:
                    if period == .week { AxisValueLabel(format: .dateTime.weekday(.abbreviated)) }
                    else { AxisValueLabel(format: .dateTime.day()) }
                }
            }
        }
            .frame(height: 164).padding(.vertical, 8)
            .accessibilityLabel(String(localized: "Время прослушивания"))
    }

    private func hours(_ plays: [StatsStore.Play]) -> String {
        let minutes = Int(plays.reduce(0) { $0 + $1.seconds } / 60)
        return minutes < 60 ? String(localized: "\(minutes) мин") : String(localized: "\(minutes / 60) ч \(minutes % 60) мин")
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(Theme.secondary)
            Text(value).font(Theme.listeningMono(.title3, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(10)))
        .overlay { RoundedRectangle(cornerRadius: Theme.radius(10)).strokeBorder(Theme.divider) }
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary).textCase(nil)
    }

    private func ranking(_ title: String, _ items: [(name: String, count: Int)]) -> some View {
        Section {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 12) {
                    Text((index + 1).formatted()).font(.callout.monospacedDigit()).foregroundStyle(Theme.accent)
                    Text(item.name).foregroundStyle(Theme.primary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Spacer()
                    Text(item.count.formatted()).font(.callout.monospacedDigit()).foregroundStyle(Theme.secondary)
                }.accessibilityElement(children: .combine)
            }
        } header: { heading(title) }
        .listRowBackground(Theme.surface)
    }
}

@MainActor @Observable
final class ListeningYearSeason {
    static let shared = ListeningYearSeason()
    private static var wallDate: Date {
        #if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["NOCTURNE_TEST_RECAP_TIMESTAMP"],
           let timestamp = TimeInterval(value) { return Date(timeIntervalSince1970: timestamp) }
        #endif
        return .now
    }

    private var sample: RecapTimeSample?
    private(set) var hintYear: Int?
    @ObservationIgnored private var wakeup: Task<Void, Never>?

    init() { refresh() }

    var trustedDate: Date? { sample?.trustedDate(at: .now) }

    func refresh() {
        let instant = ContinuousClock.now
        let date = Self.wallDate
        if let sample, sample.trustedDate(at: instant) == nil { self.sample = nil }
        // Карточка — приглашение проверить дату. Сама по себе она не даёт доступ к истории.
        hintYear = trustedDate.flatMap(ListeningYear.seasonYear) ?? ListeningYear.seasonYear(at: date)
        let monthEnd = ListeningYear.utcCalendar.dateInterval(of: .month, for: date)!.end
        let next = instant.advanced(by: .seconds(monthEnd.timeIntervalSince(date)))
        let deadline = min(sample?.expires ?? next, next)
        wakeup?.cancel()
        wakeup = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline, tolerance: .zero) } catch { return }
            self?.refresh()
        }
    }

    func verify() async throws {
        if trustedDate != nil { return }
        let started = ContinuousClock.now
        let date = try await Self.fetchDate()
        try Task.checkCancellation()
        guard let sample = RecapTimeSample(date: date, started: started, received: .now) else {
            throw URLError(.badServerResponse)
        }
        self.sample = sample
        refresh()
    }

    private static func fetchDate() async throws -> Date {
        #if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["NOCTURNE_TEST_RECAP_SERVER"] {
            guard let timestamp = TimeInterval(value) else { throw URLError(.notConnectedToInternet) }
            return Date(timeIntervalSince1970: timestamp)
        }
        #endif
        return try await RecapTimeService.fetch()
    }
}

struct ListeningYearLink: View {
    let year: Int

    var body: some View {
        NavigationLink {
            ListeningYearDestination()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "opticaldisc").font(.title).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(String(localized: "Мой год в музыке")).font(Theme.listeningMono(.headline, weight: .semibold)).fontDesign(nil)
                    .foregroundStyle(Theme.primary)
                Spacer()
                Text(verbatim: String(year)).monospacedDigit().foregroundStyle(Theme.secondary)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.radius(10)))
        }.buttonStyle(.plain).accessibilityIdentifier("recap.open")
    }
}

private struct ListeningYearDestination: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var checking = true
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let date = ListeningYearSeason.shared.trustedDate {
                if let year = ListeningYear.seasonYear(at: date) {
                    ListeningYearView(featuredYear: year).id(year)
                } else {
                    ContentUnavailableView(String(localized: "Итоги откроются в декабре"), systemImage: "calendar",
                        description: Text(String(localized: "Итоги доступны с 1 по 31 декабря по UTC.")))
                        .accessibilityIdentifier("recap.closed")
                }
            } else if checking {
                ProgressView(String(localized: "Проверяем дату…"))
            } else {
                ContentUnavailableView {
                    Label(String(localized: "Подключись к интернету"), systemImage: "wifi.slash")
                } description: {
                    Text(String(localized: "Чтобы открыть итоги, нужно сверить дату с сайтом Nocturne Player."))
                } actions: {
                    Button(String(localized: "Повторить")) { attempt += 1 }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("recap.retry")
                }
            }
        }
        .opacity(scenePhase == .background ? 0 : 1)
        .navigationTitle(String(localized: "Мой год в музыке")).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: attempt) {
            checking = true
            try? await ListeningYearSeason.shared.verify()
            if !Task.isCancelled { checking = false }
        }
    }
}

private struct ListeningYearView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    let featuredYear: Int
    @State private var year: Int
    @State private var page = 0
    @State private var snapshot: ListeningYear?
    @State private var snapshotContext: String?
    @State private var resolved: [String: Song] = [:]
    @State private var playable: [String: Song] = [:]
    @State private var remote: NavidromeClient.YearHistory?
    @State private var includeServer = true
    @State private var artwork: UIImage?
    @State private var loadingServer = false
    @State private var loadTask: Task<Void, Never>?
    @State private var message: String?
    @State private var saved = false

    private static var calendar: Calendar { ListeningYear.calendar() }
    private var context: String { "\(library.startMode.rawValue)|\(library.client?.credentials.account ?? "")|\(year)" }

    init(featuredYear: Int) {
        self.featuredYear = featuredYear
        _year = State(initialValue: featuredYear)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Label(String(localized: "Год"), systemImage: "calendar").font(.subheadline)
                    Spacer()
                    Picker(String(localized: "Год"), selection: $year) {
                        ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }.labelsHidden().accessibilityIdentifier("recap.year")
                }
                if snapshotContext == context, let snapshot {
                    if snapshot.tracks.isEmpty {
                        ContentUnavailableView(String(localized: "Пока нет прослушиваний"), systemImage: "opticaldisc",
                                               description: Text(library.isDemo ? String(localized: "Добавь свои файлы или подключи сервер, чтобы увидеть личные итоги.") :
                                                String(localized: "Слушай музыку в Nocturne. Здесь появятся треки, к которым ты возвращаешься.")))
                    } else {
                        Picker(String(localized: "Мой год в музыке"), selection: $page) {
                            Text(String(localized: "Трек года")).tag(0)
                            Text(String(localized: "Месяцы")).tag(1)
                            Text(String(localized: "Плейлист")).tag(2)
                        }.pickerStyle(.segmented).accessibilityIdentifier("recap.pages")
                        switch page {
                        case 0: highlights(snapshot)
                        case 1: months(snapshot)
                        default: playlist(snapshot)
                        }
                    }
                    if let first = snapshot.first, let last = snapshot.last {
                        let range = first.formatted(date: .abbreviated, time: .omitted) + " – " + last.formatted(date: .abbreviated, time: .omitted)
                        Text(String(localized: "Период сохранённой истории") + " · " + range)
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    if snapshot.possibleLegacyOverlap {
                        Text(String(localized: "У ранних записей есть только время зачёта. При объединении с Navidrome возможны повторы.")).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    if library.client != nil {
                        if remote != nil {
                            Toggle(String(localized: "Учитывать историю Navidrome"), isOn: $includeServer)
                                .onChange(of: includeServer) { _, _ in rebuild(remote) }
                        }
                        Button {
                            loadTask?.cancel()
                            let request = context
                            loadTask = Task { await loadServer(request) }
                        } label: {
                            if loadingServer { Label(String(localized: "Загрузка истории…"), systemImage: "clock") }
                            else { Label(remote == nil ? String(localized: "Добавить историю Navidrome") : String(localized: "Обновить историю Navidrome"),
                                         systemImage: "arrow.triangle.2.circlepath") }
                        }.disabled(loadingServer || library.isOffline).accessibilityIdentifier("recap.server")
                        if remote != nil && includeServer { Text(String(localized: "Включена история Navidrome. Время измеряется на этом устройстве.")).font(.footnote).foregroundStyle(Theme.secondary) }
                    }
                    if let message { Text(message).font(.callout).foregroundStyle(Theme.secondary).accessibilityIdentifier("recap.status") }
                } else { ProgressView().frame(maxWidth: .infinity).padding() }
            }.frame(maxWidth: 680, alignment: .leading).padding().frame(maxWidth: .infinity)
        }.background(Theme.background).navigationTitle(String(localized: "Мой год в музыке")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .task(id: context) { await loadDevice(context) }
            .task(id: context + "|" + (snapshot?.tracks.first?.song.coverArt ?? "")) {
                artwork = nil
                guard let id = snapshot?.tracks.first?.song.coverArt else { return }
                let image: UIImage?
                if LocalLibrary.isLocal(id) { image = await ArtworkCache.shared.localImage(id: id, bucket: 320) }
                else if let client = library.client { image = await ArtworkCache.shared.image(id: id, bucket: 320, client: client) }
                else { image = nil }
                if !Task.isCancelled { artwork = image }
            }
            .onDisappear { loadTask?.cancel() }
    }

    private var years: [Int] {
        let local = StatsStore.shared.plays.map { Self.calendar.component(.year, from: $0.date) }
        let oldest = library.client == nil ? featuredYear - 1 : min(2000, featuredYear)
        return Array(min(oldest, max(1970, local.min() ?? oldest))...featuredYear).reversed()
    }

    private func knownSongs() -> [String: Song] {
        var list = LocalLibrary.shared.tracks.values.filter { $0.web?.confirmed != false }.map(\.song)
        if let client = library.client {
            list += library.albumSongs.values.flatMap { $0 } + library.playlistSongs.values.flatMap { $0 }
            list += library.starredSongs + library.newestSongs
            if DownloadStore.shared.clientAccount == client.credentials.account { list += DownloadStore.shared.songs }
        }
        return Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func loadDevice(_ request: String) async {
        loadTask?.cancel()
        loadingServer = false
        snapshot = nil
        snapshotContext = nil
        remote = nil
        page = 0
        saved = false
        message = nil
        let account = library.client?.credentials.account
        let cache = if let account { await StatsStore.shared.readHistory(account: account, year: year) } else { nil as NavidromeClient.YearHistory? }
        guard !Task.isCancelled, context == request else { return }
        rebuild(cache)
    }

    private func rebuild(_ history: NavidromeClient.YearHistory?) {
        guard let now = ListeningYearSeason.shared.trustedDate, ListeningYear.seasonYear(at: now) == featuredYear else { return }
        snapshotContext = context
        remote = history
        saved = false
        let known = knownSongs().merging(history?.songs ?? [:]) { current, _ in current }
        let local = library.isDemo ? [] : StatsStore.shared.yearEvents(account: library.client?.credentials.account, known: known)
        snapshot = ListeningYear(year: year, calendar: Self.calendar, local: local, remote: includeServer ? history?.events ?? [] : [],
                                 songs: known, now: now)
        var available = known
        for event in local where !LocalLibrary.isLocal(event.song.id) && (event.matchesServer || event.mayOverlapServer) {
            available[event.song.id] = event.song
        }
        resolved = available
        if library.isOffline { available = available.filter { LocalLibrary.isLocal($0.key) || DownloadStore.shared.localURL(for: $0.key) != nil } }
        playable = available
    }

    private func loadServer(_ request: String) async {
        guard let client = library.client, let now = ListeningYearSeason.shared.trustedDate,
              ListeningYear.seasonYear(at: now) == featuredYear else { return }
        loadingServer = true
        message = nil
        defer { if context == request { loadingServer = false } }
        do {
            let history = try await client.yearHistory(in: ListeningYear.interval(year, calendar: Self.calendar), known: knownSongs(),
                                                       now: now)
            guard !Task.isCancelled, context == request, let latest = ListeningYearSeason.shared.trustedDate,
                  ListeningYear.seasonYear(at: latest) == featuredYear else { return }
            includeServer = true
            rebuild(history)
            try StatsStore.shared.cacheHistory(history, account: client.credentials.account, year: year)
        } catch {
            guard !Task.isCancelled, context == request else { return }
            switch error {
            case MusicError.http(404), MusicError.http(405), is DecodingError:
                message = String(localized: "История сервера доступна в Navidrome 0.64 и новее. Здесь показана сохранённая история.")
            default:
                message = String(localized: "Не удалось обновить историю. Сохранённые итоги доступны.")
            }
        }
    }

    private func highlights(_ recap: ListeningYear) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let top = recap.tracks.first {
                YearSleeve(year: year, top: top, stats: sleeveStats(recap), artwork: artwork).aspectRatio(1.48, contentMode: .fit)
                if let song = playable[top.id] {
                    Button { play([song]) } label: { Label(String(localized: "Слушать трек года"), systemImage: "play.fill").foregroundStyle(Theme.onAccent) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("recap.playTop")
                }
                metric(String(localized: "Прослушивания трека"), String(top.count))
            }
            if let artist = recap.topArtist { metric(String(localized: "Исполнитель года"), artist) }
            metric(String(localized: "Дней с музыкой"), String(recap.activeDays))
            if recap.seconds > 0 {
                metric(String(localized: "Время на этом устройстве"), (recap.estimated ? "≈ " : "") + duration(recap.seconds))
            }
            Button { page = 1 } label: { Label(String(localized: "Год по месяцам"), systemImage: "arrow.right") }
                .accessibilityIdentifier("recap.next")
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
            Spacer()
            Text(value).font(Theme.listeningMono(.headline)).fontDesign(nil).multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    private func months(_ recap: ListeningYear) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "Год по месяцам")).font(.title2.bold())
            if let peak = recap.months.max(by: { ($0.count, $0.date) < ($1.count, $1.date) }) {
                metric(String(localized: "Самый активный месяц"), peak.date.formatted(.dateTime.month(.wide)))
            }
            ForEach(recap.months) { month in
                Button {
                    if let song = playable[month.track.id] { play([song]) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(month.date, format: .dateTime.month(.wide)).font(.headline)
                            Text([month.track.song.title, month.track.song.artist].compactMap { $0 }.joined(separator: " · ")).font(.subheadline)
                            if let artist = month.artist { Text(String(localized: "Исполнитель месяца") + " · " + artist).font(.footnote).foregroundStyle(Theme.secondary) }
                        }
                        Spacer()
                        Text(month.count, format: .number).monospacedDigit().accessibilityLabel(String(localized: "Прослушивания") + " " + String(month.count))
                        if playable[month.track.id] != nil { Image(systemName: "play.fill").foregroundStyle(Theme.accent) }
                    }.padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(playable[month.track.id] == nil)
                Divider()
            }
            Button { page = 2 } label: { Label(String(localized: "Плейлист года"), systemImage: "arrow.right") }
                .accessibilityIdentifier("recap.playlist")
        }
    }

    private func play(_ songs: [Song]) {
        guard snapshotContext == context, !songs.isEmpty else { return }
        player.play(songs, shuffle: false, client: library.client)
    }

    private func playlist(_ recap: ListeningYear) -> some View {
        let songs = recap.tracks.compactMap { resolved[$0.id] }
        let toPlay = recap.tracks.compactMap { playable[$0.id] }
        let title = String(localized: "Мой") + " " + String(year)
        return LazyVStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold())
            if !songs.isEmpty {
                Button { play(toPlay) } label: { Label(String(localized: "Слушать"), systemImage: "play.fill").foregroundStyle(Theme.onAccent) }
                    .buttonStyle(.borderedProminent).disabled(toPlay.isEmpty).accessibilityIdentifier("recap.play")
                Button {
                    guard snapshotContext == context else { return }
                    do {
                        try LocalLibrary.shared.saveYearPlaylist(year: year, name: title, songs: songs, account: library.client?.credentials.account)
                        saved = true
                    } catch { message = LibraryStore.message(error) }
                } label: { Label(saved ? String(localized: "Сохранено") : String(localized: "Сохранить плейлист"), systemImage: saved ? "checkmark" : "text.badge.plus") }
                    .disabled(saved || loadingServer).accessibilityIdentifier("recap.save")
            }
            if songs.count < recap.tracks.count {
                Text(String(localized: "Недоступные треки пропущены при воспроизведении и сохранении.")).font(.footnote).foregroundStyle(Theme.secondary)
            }
            if let top = recap.tracks.first {
                Button {
                    let poster = YearSleeve(year: year, top: top, stats: sleeveStats(recap), artwork: artwork, poster: true)
                        .frame(width: 360, height: 640).environment(\.locale, .current)
                    let renderer = ImageRenderer(content: poster)
                    renderer.scale = 3
                    if let image = renderer.uiImage { ShareSheet.present([image]) }
                } label: { Label(String(localized: "Поделиться карточкой"), systemImage: "square.and.arrow.up") }
                    .disabled(loadingServer).accessibilityIdentifier("recap.share")
            }

            ForEach(Array(recap.tracks.enumerated()), id: \.element.id) { index, track in
                Button { if let song = playable[track.id] { play([song]) } } label: {
                    HStack(spacing: 12) {
                        Text(String(index + 1)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading) {
                            Text(track.song.title).font(.body)
                            if let artist = track.song.artist { Text(artist).font(.subheadline).foregroundStyle(Theme.secondary) }
                        }
                        Spacer()
                        Text(String(track.count)).monospacedDigit().foregroundStyle(Theme.secondary)
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(playable[track.id] == nil)
            }
        }
    }

    private func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes == 0 { return String(localized: "Меньше минуты") }
        return minutes < 60 ? String(localized: "\(minutes) мин") : String(localized: "\(minutes / 60) ч \(minutes % 60) мин")
    }

    private func sleeveStats(_ recap: ListeningYear) -> String {
        let time = (recap.estimated ? "≈ " : "") + duration(recap.seconds) + " · " + String(localized: "На этом устройстве")
        let listens = String(localized: "Прослушивания") + " · " + String(recap.count)
        let artists = String(localized: "Исполнителей") + " · " + String(recap.artistCount)
        return [recap.seconds >= 60 ? time : listens, recap.artistCount > 0 ? artists : nil].compactMap { $0 }.joined(separator: "\n")
    }
}

private struct YearSleeve: View {
    let year: Int
    let top: ListeningYear.Track
    let stats: String
    let artwork: UIImage?
    var poster = false
    private let accent = Color(red: 0.67, green: 0.71, blue: 1)

    var body: some View {
        ZStack(alignment: .leading) {
            Color(red: 0.043, green: 0.048, blue: 0.075)
            Canvas { graphics, size in
                let diameter = max(size.width * 1.18, size.height * 0.79)
                let rect = CGRect(x: size.width * (poster ? 0.38 : 0.28), y: size.height * (poster ? 0.10 : -0.07), width: diameter, height: diameter)
                let grad = Gradient(colors: [.white.opacity(0.12), .black, accent.opacity(0.45), .black, .white.opacity(0.11), .black])
                graphics.fill(Path(ellipseIn: rect), with: .conicGradient(grad, center: CGPoint(x: rect.midX, y: rect.midY)))
                for ring in 0..<62 {
                    let edge = CGFloat(ring) * diameter / 200
                    graphics.stroke(Path(ellipseIn: rect.insetBy(dx: edge, dy: edge)), with: .color(.white.opacity(0.18)), lineWidth: 0.55)
                }
                let label = rect.insetBy(dx: diameter * 0.33, dy: diameter * 0.33)
                graphics.fill(Path(ellipseIn: label), with: .color(accent))
                if let artwork {
                    graphics.drawLayer { layer in
                        layer.clip(to: Path(ellipseIn: label.insetBy(dx: 2, dy: 2)))
                        let side = max(1, min(artwork.size.width, artwork.size.height))
                        let width = label.width * artwork.size.width / side, height = label.height * artwork.size.height / side
                        layer.draw(Image(uiImage: artwork), in: CGRect(x: label.midX - width / 2, y: label.midY - height / 2, width: width, height: height))
                    }
                }
                graphics.fill(Path(ellipseIn: rect.insetBy(dx: diameter * 0.484, dy: diameter * 0.484)), with: .color(.black))
            }.accessibilityHidden(true)
            LinearGradient(colors: [.black.opacity(0.57), .clear], startPoint: .leading, endPoint: .trailing)
            VStack(alignment: .leading, spacing: poster ? 12 : 5) {
                if poster { Text(verbatim: "Nocturne Player").font(.system(size: 17, weight: .semibold, design: .monospaced)) }
                Text(String(localized: "Мой год в музыке")).font(.system(size: poster ? 34 : 19, weight: .bold)).foregroundStyle(.white)
                Text(verbatim: String(year)).font(.system(size: poster ? 60 : 38, weight: .bold, design: .monospaced)).foregroundStyle(accent)
                Spacer(minLength: 10)
                Text(String(localized: "Трек года")).font(.subheadline).foregroundStyle(accent)
                Text(top.song.title).font(poster ? .largeTitle.bold() : .title2.bold()).lineLimit(poster ? 4 : 2).minimumScaleFactor(0.8)
                if let artist = top.song.artist { Text(artist).font(.headline).lineLimit(2) }
                if poster { Divider().overlay(accent).padding(.vertical, 6); Text(stats).font(.subheadline.monospaced()) }
            }.padding(poster ? 24 : 16).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }.clipShape(RoundedRectangle(cornerRadius: poster ? 0 : 12))
    }
}
