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

private enum YearInk {
    static let paper = Color(red: 0.045, green: 0.052, blue: 0.12)
    static let panel = Color(red: 0.075, green: 0.09, blue: 0.175)
    static let lilac = Color(red: 0.72, green: 0.76, blue: 1)
    static let blue = Color(red: 0.32, green: 0.39, blue: 0.97)
    static let muted = Color(red: 0.77, green: 0.79, blue: 0.87)
}

private struct YearSignalField: View {
    var body: some View {
        Canvas { context, size in
            let image = context.resolve(Image("RecapSignal"))
            guard image.size.width > 0, image.size.height > 0 else { return }
            // Обложка может быть широкой и низкой. Область попадания должна ограничиваться видимым баннером.
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let width = image.size.width * scale, height = image.size.height * scale
            context.draw(image, in: CGRect(x: size.width - width, y: (size.height - height) / 2, width: width, height: height))
        }
        .overlay {
            LinearGradient(colors: [YearInk.paper.opacity(0.90), YearInk.paper.opacity(0.42), .clear],
                           startPoint: .leading, endPoint: .trailing)
        }
        .background(YearInk.paper).accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct YearChapterLabel: View {
    let number: Int
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: String(format: "%02d / 03", number)).foregroundStyle(YearInk.lilac)
            Rectangle().fill(YearInk.lilac.opacity(0.55)).frame(width: 20, height: 1)
            Text(title).foregroundStyle(.white)
        }.font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil)
            .accessibilityElement(children: .combine)
    }
}

struct ListeningYearLink: View {
    let year: Int

    var body: some View {
        NavigationLink {
            ListeningYearDestination()
        } label: {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: String(year)).font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil)
                        .foregroundStyle(YearInk.lilac)
                    Text(String(localized: "Мой год в музыке")).font(.title2.weight(.heavy))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.body.bold()).padding(10)
                    .background(YearInk.paper.opacity(0.78), in: Circle()).accessibilityHidden(true)
            }.foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, minHeight: 91, alignment: .leading)
                .background { YearSignalField() }.clipShape(RoundedRectangle(cornerRadius: Theme.radius(16)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(String(localized: "Мой год в музыке"))
            .accessibilityValue(String(year)).accessibilityIdentifier("recap.open")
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

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760 && !typeSize.isAccessibilitySize
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if snapshotContext == context, let snapshot {
                            if snapshot.tracks.isEmpty {
                                emptyChapter(snapshot)
                            } else {
                                chapterNavigation.accessibilityIdentifier("recap.pages").id("recap.chapters")
                                switch page {
                                case 0: highlights(snapshot, wide: wide)
                                case 1: months(snapshot, wide: wide)
                                default: playlist(snapshot)
                                }
                            }
                            historyDetails(snapshot)
                        } else { ProgressView().frame(maxWidth: .infinity).padding() }
                    }
                    .frame(maxWidth: 960, alignment: .leading)
                    .padding(.horizontal, wide ? 28 : 16).padding(.vertical, 12).frame(maxWidth: .infinity)
                    .padding(.bottom, player.current == nil ? 0 : 54)
                }
                .onChange(of: page) { _, _ in reader.scrollTo("recap.chapters", anchor: .top) }
            }
        }
        .background(Theme.background).navigationTitle(String(localized: "Мой год в музыке"))
        .navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if library.client != nil, snapshot?.tracks.isEmpty == false {
                    serverButton.labelStyle(.iconOnly)
                }
                Picker(String(localized: "Год"), selection: $year) {
                    ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("recap.year")
            }
        }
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

    @ViewBuilder private var chapterNavigation: some View {
        let picker = Picker(String(localized: "Мой год в музыке"), selection: $page) {
            Text(String(localized: "Трек года")).tag(0)
            Text(String(localized: "Месяцы")).tag(1)
            Text(String(localized: "Плейлист")).tag(2)
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu).controlSize(.large)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func emptyChapter(_ recap: ListeningYear) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: String(year)).font(.system(.largeTitle, design: .default, weight: .black))
                Spacer()
            }.foregroundStyle(.white).padding(22).frame(minHeight: 132, alignment: .top)
                .background { YearSignalField() }
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "Пока нет прослушиваний")).font(.title2.bold()).foregroundStyle(.white)
                Text(library.isDemo ? String(localized: "Добавь свои файлы или подключи сервер, чтобы увидеть личные итоги.") :
                     String(localized: "Слушай музыку в Nocturne. Здесь появятся треки, к которым ты возвращаешься."))
                    .font(.body).foregroundStyle(YearInk.muted).fixedSize(horizontal: false, vertical: true)
                if recap.seconds > 0 {
                    Text(String(localized: "Время на этом устройстве") + " · " + (recap.estimated ? "≈ " : "") + duration(recap.seconds))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(YearInk.lilac)
                }
                if library.client != nil {
                    serverButton.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(YearInk.lilac)
                }
            }.padding(20)
        }.frame(maxWidth: .infinity, alignment: .leading).background(YearInk.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius(18)))
    }

    @ViewBuilder private func historyDetails(_ snapshot: ListeningYear) -> some View {
        VStack(alignment: .leading, spacing: 11) {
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
                if remote != nil && includeServer { Text(String(localized: "Включена история Navidrome. Время измеряется на этом устройстве.")).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            if let message { Text(message).font(.callout).foregroundStyle(Theme.secondary).accessibilityIdentifier("recap.status") }
        }
    }

    private var serverButton: some View {
        let title = loadingServer ? String(localized: "Загрузка истории…") :
            (remote == nil ? String(localized: "Добавить историю Navidrome") : String(localized: "Обновить историю Navidrome"))
        return Button {
            loadTask?.cancel()
            let request = context
            loadTask = Task { await loadServer(request) }
        } label: {
            Label(title, systemImage: loadingServer ? "clock" : "icloud.and.arrow.down")
        }.disabled(loadingServer || library.isOffline).help(title).accessibilityIdentifier("recap.server")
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

    @ViewBuilder private func highlights(_ recap: ListeningYear, wide: Bool) -> some View {
        if let top = recap.tracks.first {
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 22)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            layout {
                YearTrackPanel(year: year, top: top, artwork: artwork, wide: wide,
                               canPlay: playable[top.id] != nil, canShare: !loadingServer) {
                    if let song = playable[top.id] { play([song]) }
                } share: {
                    sharePoster(top, recap: recap)
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    if let artist = recap.topArtist {
                        VStack(alignment: .leading, spacing: 7) {
                            Label(String(localized: "Исполнитель года"), systemImage: "mic.fill")
                                .font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.secondary)
                            Text(artist).font(.title2.weight(.heavy)).foregroundStyle(Theme.primary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(14)))
                            .accessibilityElement(children: .combine)
                    }
                    let columns = Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        metric(String(localized: "Прослушивания трека"), String(top.count))
                        metric(String(localized: "Дней с музыкой"), String(recap.activeDays))
                        if recap.seconds > 0 {
                            metric(String(localized: "Время на этом устройстве"), (recap.estimated ? "≈ " : "") + duration(recap.seconds))
                        }
                    }
                    nextChapter(String(localized: "Год по месяцам"), page: 1)
                        .accessibilityIdentifier("recap.next")
                }.frame(maxWidth: wide ? 290 : .infinity, alignment: .leading)
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(Theme.listeningMono(.title2, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.primary)
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
    }

    private func nextChapter(_ title: String, page target: Int) -> some View {
        Button { page = target } label: {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }.padding(.horizontal, 16).padding(.vertical, 12).foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.radius(12)))
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func months(_ recap: ListeningYear, wide: Bool) -> some View {
        if let peak = recap.months.max(by: { ($0.count, $0.date) < ($1.count, $1.date) }) {
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            layout {
                VStack(alignment: .leading, spacing: 18) {
                    YearChapterLabel(number: 2, title: String(localized: "Год по месяцам"))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(localized: "Самый активный месяц")).font(.subheadline).foregroundStyle(YearInk.muted)
                        Text(peak.date.formatted(.dateTime.month(.wide)).capitalized)
                            .font(.largeTitle.weight(.black)).foregroundStyle(.white)
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("recap.peak")
                    YearRhythm(months: recap.months, peak: peak)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .background { YearSignalField().overlay(YearInk.paper.opacity(0.52)) }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius(18)))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(recap.months) { month in
                        Button {
                            if let song = playable[month.track.id] { play([song]) }
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                Text(verbatim: String(format: "%02d", Self.calendar.component(.month, from: month.date)))
                                    .font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil).foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(month.date.formatted(.dateTime.month(.wide)).capitalized)
                                        .font(.headline).foregroundStyle(Theme.primary)
                                    Text([month.track.song.title, month.track.song.artist].compactMap { $0 }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(Theme.secondary)
                                    if let artist = month.artist, artist != month.track.song.artist {
                                        Text(String(localized: "Исполнитель месяца") + " · " + artist).font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text(month.count, format: .number).font(Theme.listeningMono(.subheadline)).fontDesign(nil)
                                    .accessibilityLabel(String(localized: "Прослушивания") + " " + String(month.count))
                                if playable[month.track.id] != nil {
                                    Image(systemName: "play.fill").font(.caption).foregroundStyle(Theme.accent).accessibilityHidden(true)
                                }
                            }.padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(playable[month.track.id] == nil)
                        Divider()
                    }
                    nextChapter(String(localized: "Плейлист года"), page: 2)
                        .padding(.top, 12).accessibilityIdentifier("recap.playlist")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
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
        return LazyVStack(alignment: .leading, spacing: 12) {
            let coverIDs = recap.tracks.compactMap(\.song.coverArt).reduce(into: [String]()) { ids, id in
                if ids.count < 3, !ids.contains(id) { ids.append(id) }
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    YearChapterLabel(number: 3, title: String(localized: "Плейлист года"))
                    Text(title).font(.largeTitle.weight(.black)).foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                if !coverIDs.isEmpty, !typeSize.isAccessibilitySize {
                    ZStack {
                        ForEach(Array(coverIDs.reversed().enumerated()), id: \.element) { index, id in
                            let depth = coverIDs.count - 1 - index
                            Cover(id: id, size: 62)
                                .shadow(color: .black.opacity(0.35), radius: 3)
                                .rotationEffect(.degrees(Double(depth) * 8))
                                .offset(x: CGFloat(depth) * 9, y: CGFloat(-depth) * 2)
                        }
                    }.frame(width: 84).padding(.trailing, 6).accessibilityHidden(true)
                }
            }.padding(17).frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
                .background { YearSignalField() }.clipShape(RoundedRectangle(cornerRadius: Theme.radius(17)))
            if !songs.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { playlistActions(title: title, songs: songs, playable: toPlay) }
                    VStack(alignment: .leading, spacing: 8) { playlistActions(title: title, songs: songs, playable: toPlay) }
                }
            }
            if let top = recap.tracks.first {
                Button {
                    sharePoster(top, recap: recap)
                } label: { Label(String(localized: "Поделиться карточкой"), systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
                    .disabled(loadingServer).accessibilityIdentifier("recap.share")
            }
            if songs.count < recap.tracks.count {
                Text(String(localized: "Недоступные треки пропущены при воспроизведении и сохранении.")).font(.footnote).foregroundStyle(Theme.secondary)
            }
            ForEach(Array(recap.tracks.enumerated()), id: \.element.id) { index, track in
                Button { if let song = playable[track.id] { play([song]) } } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: String(format: "%02d", index + 1)).font(Theme.listeningMono(.caption, weight: .semibold))
                            .fontDesign(nil).foregroundStyle(Theme.accent)
                        Cover(id: track.song.coverArt, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.song.title).font(.headline)
                            if let artist = track.song.artist { Text(artist).font(.subheadline).foregroundStyle(Theme.secondary) }
                        }
                        Spacer(minLength: 0)
                        Text(track.count, format: .number).font(Theme.listeningMono(.subheadline)).fontDesign(nil).foregroundStyle(Theme.secondary)
                            .accessibilityLabel(String(localized: "Прослушивания") + " " + String(track.count))
                    }.padding(.vertical, 4).frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(playable[track.id] == nil)
                Divider()
            }
        }
    }

    @ViewBuilder private func playlistActions(title: String, songs: [Song], playable: [Song]) -> some View {
        Button { play(playable) } label: {
            Label(String(localized: "Слушать"), systemImage: "play.fill").font(.headline).foregroundStyle(Theme.onAccent)
        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
            .disabled(playable.isEmpty).accessibilityIdentifier("recap.play")
        Button {
            guard snapshotContext == context else { return }
            do {
                try LocalLibrary.shared.saveYearPlaylist(year: year, name: title, songs: songs, account: library.client?.credentials.account)
                saved = true
            } catch { message = LibraryStore.message(error) }
        } label: {
            Label(saved ? String(localized: "Сохранено") : String(localized: "Сохранить плейлист"), systemImage: saved ? "checkmark" : "text.badge.plus")
                .font(.subheadline.weight(.semibold))
        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
            .disabled(saved || loadingServer).accessibilityIdentifier("recap.save")
    }

    private func sharePoster(_ top: ListeningYear.Track, recap: ListeningYear) {
        let poster = YearPoster(year: year, top: top, stats: sleeveStats(recap), artwork: artwork)
            .frame(width: 360, height: 640).environment(\.locale, .current)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Nocturne-Share-" + UUID().uuidString, isDirectory: true)
        do {
            guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("Nocturne-" + String(year) + ".png")
            try data.write(to: file, options: .atomic)
            // Файл должен оставаться доступен расширению, пока системное меню завершает передачу.
            ShareSheet.present([file]) { try? FileManager.default.removeItem(at: folder) }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            message = LibraryStore.message(error)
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

private struct YearTrackPanel: View {
    let year: Int
    let top: ListeningYear.Track
    let artwork: UIImage?
    let wide: Bool
    let canPlay: Bool
    let canShare: Bool
    let play: () -> Void
    let share: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var yearSize: CGFloat = 66

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                YearChapterLabel(number: 1, title: String(localized: "Трек года"))
                Text(verbatim: String(year)).font(.system(size: min(yearSize, 88), weight: .black)).tracking(-4)
                    .foregroundStyle(.white)
            }.padding(19).frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background { YearSignalField() }
            VStack(alignment: .leading, spacing: 14) {
                let infoLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 13))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: 13))
                infoLayout {
                    if let artwork { YearAlbumThumb(artwork: artwork, side: wide ? 118 : 90) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(top.song.title).font(.title.weight(.heavy)).foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        if let artist = top.song.artist, !artist.isEmpty {
                            Text(artist).font(.headline).foregroundStyle(YearInk.muted)
                        }
                    }
                }
                HStack(spacing: 10) {
                    if canPlay {
                        Button(action: play) {
                            Label(String(localized: "Слушать трек года"), systemImage: "play.fill")
                                .font(.subheadline.weight(.bold)).foregroundStyle(YearInk.paper)
                                .padding(.horizontal, 15).padding(.vertical, 9).frame(minHeight: 44)
                                .background(.white, in: Capsule())
                        }.buttonStyle(.plain).accessibilityIdentifier("recap.playTop")
                    }
                    Button(action: share) {
                        Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44).foregroundStyle(.white)
                            .overlay { Circle().strokeBorder(YearInk.lilac.opacity(0.55)) }
                    }.buttonStyle(.plain).disabled(!canShare)
                        .accessibilityLabel(String(localized: "Поделиться карточкой")).accessibilityIdentifier("recap.share")
                }
            }.padding(18)
        }.frame(maxWidth: .infinity, alignment: .leading).background(YearInk.panel)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius(18)))
    }
}

private struct YearAlbumThumb: View {
    let artwork: UIImage
    let side: CGFloat

    var body: some View {
        Image(uiImage: artwork).resizable().scaledToFill().frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityHidden(true)
    }
}

private struct YearRhythm: View {
    let months: [ListeningYear.Month]
    let peak: ListeningYear.Month
    @Environment(\.locale) private var locale

    var body: some View {
        let calendar = Self.monthCalendar(locale)
        let values = Dictionary(uniqueKeysWithValues: months.map { (calendar.component(.month, from: $0.date), $0.count) })
        let labels = calendar.veryShortStandaloneMonthSymbols
        let peakNumber = calendar.component(.month, from: peak.date)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(1...12, id: \.self) { month in
                let value = values[month] ?? 0
                VStack(spacing: 5) {
                    Capsule().fill(month == peakNumber ? .white : (value > 0 ? YearInk.lilac : .white.opacity(0.32)))
                        .frame(maxWidth: .infinity)
                        .frame(height: value == 0 ? 2 : max(5, 65 * CGFloat(value) / CGFloat(peak.count)))
                    Text(labels[month - 1].uppercased()).font(.caption2.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(YearInk.muted)
                }
            }
        }.accessibilityHidden(true)
    }

    private static func monthCalendar(_ locale: Locale) -> Calendar {
        var calendar = ListeningYear.calendar()
        calendar.locale = locale
        return calendar
    }
}

private struct YearPoster: View {
    let year: Int
    let top: ListeningYear.Track
    let stats: String
    let artwork: UIImage?

    var body: some View {
        ZStack {
            YearInk.paper
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "NOCTURNE PLAYER").font(Theme.listeningMono(.caption, weight: .semibold)).fontDesign(nil)
                        .tracking(1).foregroundStyle(YearInk.lilac)
                    Spacer()
                    Text(String(localized: "Мой год в музыке")).font(.system(size: 23, weight: .bold)).foregroundStyle(.white)
                    HStack(alignment: .bottom, spacing: 8) {
                        Text(verbatim: String(year)).font(.system(size: 78, weight: .black)).tracking(-5).foregroundStyle(.white)
                        Spacer(minLength: 0)
                        if let artwork {
                            YearAlbumThumb(artwork: artwork, side: 95)
                                .rotationEffect(.degrees(-5)).shadow(color: .black.opacity(0.38), radius: 5)
                        }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading).frame(height: 275)
                    .background { YearSignalField() }
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Трек года")).font(Theme.listeningMono(.subheadline, weight: .semibold))
                        .fontDesign(nil).foregroundStyle(YearInk.lilac)
                    Text(top.song.title).font(.system(size: 39, weight: .black)).tracking(-1.3).lineLimit(3).minimumScaleFactor(0.65)
                    if let artist = top.song.artist, !artist.isEmpty {
                        Text(artist).font(.system(size: 19, weight: .medium)).foregroundStyle(YearInk.muted).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 4)
                    Rectangle().fill(YearInk.lilac.opacity(0.45)).frame(height: 1)
                    Text(stats).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil)
                        .foregroundStyle(YearInk.lilac).lineSpacing(3)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.foregroundStyle(.white)
        }.clipped()
    }
}
