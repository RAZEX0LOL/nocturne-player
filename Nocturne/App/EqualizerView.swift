import Charts
import SwiftUI

struct EqualizerView: View {
    @Environment(PlayerStore.self) private var player
    @State private var settings = AudioEffects.shared.settings
    @AppStorage(AudioEffects.presetKey) private var preset = AudioEffects.Preset.flat
    @Environment(\.dynamicTypeSize) private var typeSize

    private var customGains: [Float]? {
        let saved = UserDefaults.standard.array(forKey: "eq.customGains") as? [NSNumber]
        guard let saved, saved.count == AudioEffects.frequencies.count else { return nil }
        let gains = saved.map(\.floatValue)
        return gains.allSatisfy { $0.isFinite && (-12...12).contains($0) } ? gains : nil
    }

    var body: some View {
        Form {
            Section {
                Toggle(String(localized: "Эквалайзер"), isOn: Binding(get: { settings.enabled }, set: { value in apply { $0.enabled = value } }))
                    .accessibilityIdentifier("eq.enabled")
                Picker(String(localized: "Пресет"), selection: Binding(get: { preset }, set: select)) {
                    ForEach(AudioEffects.Preset.allCases.filter { $0 != .custom || preset == .custom || customGains != nil }) {
                        Text($0.title).tag($0)
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("eq.preset")
                Chart {
                    RuleMark(y: .value("dB", 0)).foregroundStyle(Theme.divider)
                    ForEach(settings.gains.indices, id: \.self) { i in
                        LineMark(x: .value("Band", i), y: .value("dB", settings.gains[i]))
                            .foregroundStyle(settings.enabled ? Theme.accent : Theme.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .symbol(.circle)
                    }
                }
                .chartYScale(domain: -12...12).chartXAxis(.hidden)
                .chartYAxis { AxisMarks(position: .leading, values: [-12, 0, 12]) }
                .frame(height: 110).accessibilityHidden(true)
            } footer: { Text(String(localized: "Работает для потока и скачанных треков. Изменения слышны сразу.")) }
            .listRowBackground(Theme.surface)
            Section {
                ForEach(AudioEffects.frequencies.indices, id: \.self) { band in
                    let name = frequencyLabel(AudioEffects.frequencies[band])
                    let gain = gainLabel(settings.gains[band])
                    let slider = Slider(value: Binding(get: { Double(settings.gains[band]) }, set: { value in
                        preset = .custom
                        apply { $0.gains[band] = Float(value.rounded()) }
                        UserDefaults.standard.set(settings.gains, forKey: "eq.customGains")
                    }), in: -12...12, step: 1)
                        .accessibilityLabel(name).accessibilityValue(gain).accessibilityIdentifier("eq.band.\(band)")
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading) {
                            LabeledContent(name, value: gain).accessibilityHidden(true)
                            slider
                        }
                    } else {
                        HStack(spacing: 12) {
                            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.primary)
                                .frame(minWidth: 62, alignment: .leading).accessibilityHidden(true)
                            slider
                            Text(gain).font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary)
                                .frame(minWidth: 57, alignment: .trailing).accessibilityHidden(true)
                        }.frame(minHeight: 44)
                    }
                }.disabled(!settings.enabled)
            } header: {
                Text(String(localized: "Полосы, дБ")).font(Theme.listeningMono(.subheadline, weight: .semibold)).fontDesign(nil).textCase(nil)
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle(String(localized: "Эквалайзер")).navigationBarTitleDisplayMode(.inline)
    }

    private func gainLabel(_ value: Float) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
        return String(localized: "\(number) дБ")
    }

    private func frequencyLabel(_ frequency: Double) -> String {
        if frequency >= 1000 {
            return String(localized: "\((frequency / 1000).formatted(.number.precision(.fractionLength(0...1)))) кГц")
        }
        return String(localized: "\(Int(frequency)) Гц")
    }

    private func select(_ newValue: AudioEffects.Preset) {
        if preset == .custom { UserDefaults.standard.set(settings.gains, forKey: "eq.customGains") }
        guard let gains = newValue.gains ?? customGains else { return }
        preset = newValue
        apply { $0.gains = gains; $0.enabled = true }
    }

    private func apply(_ change: (inout AudioEffects.Settings) -> Void) {
        let wasEnabled = AudioEffects.shared.settings.enabled
        AudioEffects.shared.update(change)
        settings = AudioEffects.shared.settings
        if wasEnabled != settings.enabled { player.refreshAudioEffects() }
    }
}
