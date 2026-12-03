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
                if !stats.plays.isEmpty {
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
