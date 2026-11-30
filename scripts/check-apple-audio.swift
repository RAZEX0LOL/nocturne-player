// Из корня репозитория на macOS:
// xcrun swiftc -swift-version 6 -O Nocturne/App/{AudioEffects,Log}.swift scripts/check-apple-audio.swift -o build/check-apple-audio && build/check-apple-audio
import AVFoundation
import Foundation

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@main private enum AudioEffectsCheck {
    @MainActor static func main() async throws {
        let defaults = UserDefaults.standard
        let keys = [AudioEffects.enabledKey, AudioEffects.gainsKey, AudioEffects.fadeKey]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        // Последняя фонограмма имеет ID дорожки 7, поэтому подстановка ID 1 сломает проверку.
        for index in [0, 4] {
            let path = "Nocturne/Resources/Assets.xcassets/DemoAudio\(index).dataset/sample.m4a"
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CheckFailure("Missing audio: \(path)") }
            let dry = try await render(asset, track: track, equalizer: false, fade: 0)
            let bass = try await render(asset, track: track, equalizer: true, fade: 0)
            guard abs(dry[12] - bass[12]) > 0.001 else { throw CheckFailure("EQ did not affect PCM: \(path)") }
            for (enabled, reference) in [(false, dry), (true, bass)] {
                let faded = try await render(asset, track: track, equalizer: enabled, fade: 2)
                for second in 3...20 {
                    guard reference[second] > 0.001, abs(reference[second] - faded[second]) < reference[second] * 0.01 else {
                        throw CheckFailure("Unexpected RMS at \(second)s in \(path), EQ=\(enabled): \(faded[second]) vs \(reference[second])")
                    }
                }
                guard faded[0] < reference[0] * 0.7, faded[23] < reference[23] * 0.7 else {
                    throw CheckFailure("Missing fade at a track edge: \(path), EQ=\(enabled)")
                }
                print(String(format: "PASS track %d, EQ %@, fade 2 s: RMS at 12 s %.5f, at 23 s %.5f", track.trackID, String(enabled), faded[12], faded[23]))
            }
        }
    }

    @MainActor private static func render(_ asset: AVAsset, track: AVAssetTrack, equalizer: Bool, fade: Double) async throws -> [Double] {
        AudioEffects.shared.update { $0.enabled = equalizer; $0.gains = AudioEffects.Preset.bass.gains! }
        UserDefaults.standard.set(fade, forKey: AudioEffects.fadeKey)
        let item = AVPlayerItem(asset: asset)
        await AudioEffects.shared.attach(to: item)
        let tap = item.audioMix?.inputParameters.first?.audioTapProcessor
        guard (tap != nil) == equalizer, (item.audioMix != nil) == (equalizer || fade > 0) else {
            throw CheckFailure("Unexpected processing graph: EQ=\(equalizer), fade=\(fade)")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        output.audioMix = item.audioMix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CheckFailure("Cannot start AVAssetReader") }
        var energy = [Double](repeating: 0, count: 24)
        var count = [Int](repeating: 0, count: 24)
        while let sample = output.copyNextSampleBuffer() {
            let firstFrame = sample.presentationTimeStamp.convertScale(44_100, method: .roundHalfAwayFromZero).value
            guard let block = sample.dataBuffer else { throw CheckFailure("Missing PCM block") }
            var pcm = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            guard pcm.count == sample.numSamples * 2, !pcm.isEmpty else { throw CheckFailure("Unexpected stereo PCM layout") }
            let status = pcm.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: raw.baseAddress!)
            }
            guard status == noErr else { throw CheckFailure("Cannot read PCM block: \(status)") }
            // Декодер может вернуть буферы разной длины для одного файла. Сравниваем
            // одинаковые секунды записи, в том числе когда граница проходит внутри буфера.
            for frame in 0..<sample.numSamples {
                let position = firstFrame + Int64(frame)
                guard position >= 0 else { continue }
                let second = Int(position / 44_100)
                guard energy.indices.contains(second) else { continue }
                let left = Double(pcm[frame * 2]), right = Double(pcm[frame * 2 + 1])
                energy[second] += left * left + right * right
                count[second] += 2
            }
        }
        guard reader.status == .completed, count.allSatisfy({ $0 > 0 }) else {
            throw reader.error ?? CheckFailure("Incomplete PCM output")
        }
        return zip(energy, count).map { sqrt($0 / Double($1)) }
    }
}
