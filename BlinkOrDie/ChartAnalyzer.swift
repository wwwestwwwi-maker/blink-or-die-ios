import Foundation
import AVFoundation

/// Генерация чарта по биту: энергетическая огибающая -> онсеты -> ноты.
/// Сид от id трека: один и тот же трек всегда даёт один и тот же чарт.
enum ChartAnalyzer {

    struct Result {
        let notes: [ChartNote]
        let duration: Double
        let onsetCount: Int
        let usedFallbackGrid: Bool
    }

    /// Синхронный анализ (вызывать с фонового потока).
    static func analyze(fileURL: URL, trackId: String, difficulty: Difficulty) -> Result {
        var duration: Double = 0
        var energies: [Double] = []
        var windowSec: Double = 0.02

        if let file = try? AVAudioFile(forReading: fileURL) {
            let format = file.processingFormat
            let sampleRate = format.sampleRate
            duration = Double(file.length) / sampleRate
            let windowFrames = max(256, Int(sampleRate * 0.02))
            windowSec = Double(windowFrames) / sampleRate
            energies = energyEnvelope(file: file, windowFrames: windowFrames)
        }

        if duration <= 0, let player = try? AVAudioPlayer(contentsOf: fileURL) {
            duration = player.duration
        }
        if duration <= 0 { duration = 30 }

        let onsets = detectOnsets(energies: energies, windowSec: windowSec,
                                  difficulty: difficulty, duration: duration)
        var rng = SeededRNG(seed: stableHash(trackId) &+ UInt64(difficulty.minNoteInterval * 1000))

        if onsets.count < 8 {
            // Фолбэк: равномерная сетка (бит не нашёлся — тихий/странный трек).
            let interval: Double
            switch difficulty {
            case .easy: interval = 0.85
            case .normal: interval = 0.65
            case .hardcore: interval = 0.5
            }
            var times: [Double] = []
            var t = 1.4
            while t < duration - 0.6 {
                times.append(t)
                t += interval
            }
            let notes = makeNotes(times: times, duration: duration, rng: &rng, difficulty: difficulty)
            return Result(notes: notes, duration: duration, onsetCount: onsets.count, usedFallbackGrid: true)
        }

        // Прореживаем онсеты по плотности сложности (детерминированно).
        var times: [Double] = []
        for onset in onsets {
            if difficulty.density >= 1.0 || rng.nextDouble() < difficulty.density {
                times.append(onset)
            }
        }
        if times.count < 8 { times = onsets }
        let notes = makeNotes(times: times, duration: duration, rng: &rng, difficulty: difficulty)
        return Result(notes: notes, duration: duration, onsetCount: onsets.count, usedFallbackGrid: false)
    }

    // MARK: - Огибающая энергии

    private static func energyEnvelope(file: AVAudioFile, windowFrames: Int) -> [Double] {
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        guard channels > 0 else { return [] }
        let chunkFrames: AVAudioFrameCount = 16384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return []
        }
        var energies: [Double] = []
        energies.reserveCapacity(Int(file.length) / windowFrames + 1)
        var sumSquares: Double = 0
        var countInWindow = 0

        while true {
            do {
                try file.read(into: buffer, frameCount: chunkFrames)
            } catch {
                break
            }
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            guard let channelData = buffer.floatChannelData else { break }
            for frame in 0..<frames {
                var sample: Double = 0
                for ch in 0..<channels {
                    sample += Double(channelData[ch][frame])
                }
                sample /= Double(channels)
                sumSquares += sample * sample
                countInWindow += 1
                if countInWindow >= windowFrames {
                    energies.append(sqrt(sumSquares / Double(countInWindow)))
                    sumSquares = 0
                    countInWindow = 0
                }
            }
            if frames < Int(chunkFrames) { break }
        }
        if countInWindow > 0 {
            energies.append(sqrt(sumSquares / Double(countInWindow)))
        }
        return energies
    }

    // MARK: - Онсеты

    private static func detectOnsets(energies: [Double], windowSec: Double,
                                     difficulty: Difficulty, duration: Double) -> [Double] {
        guard energies.count > 50 else { return [] }
        // Спектральный флюкс в упрощённом виде: рост энергии.
        var flux: [Double] = [0]
        flux.reserveCapacity(energies.count)
        for i in 1..<energies.count {
            flux.append(max(0, energies[i] - energies[i - 1]))
        }
        // Адаптивный порог: локальное среднее флюкса в окне ~1 сек.
        let radius = max(10, Int(0.5 / windowSec))
        var prefix: [Double] = [0]
        prefix.reserveCapacity(flux.count + 1)
        for value in flux { prefix.append(prefix[prefix.count - 1] + value) }

        func localMean(_ index: Int) -> Double {
            let lo = max(0, index - radius)
            let hi = min(flux.count, index + radius)
            guard hi > lo else { return 0 }
            return (prefix[hi] - prefix[lo]) / Double(hi - lo)
        }

        let minInterval = difficulty.minNoteInterval
        var onsets: [Double] = []
        var lastOnsetTime: Double = -10
        // Пики флюкса выше порога, с минимальным интервалом.
        // Если рядом два пика — берём более сильный (жадный проход по силе).
        var candidates: [(index: Int, strength: Double)] = []
        for i in 2..<(flux.count - 2) {
            let time = Double(i) * windowSec
            if time < 1.1 || time > duration - 0.5 { continue }
            let value = flux[i]
            if value <= flux[i - 1] || value < flux[i + 1] { continue }
            let threshold = localMean(i) * 1.9 + 0.004
            if value > threshold {
                candidates.append((index: i, strength: value))
            }
        }
        candidates.sort { $0.strength > $1.strength }
        var acceptedTimes: [Double] = []
        for candidate in candidates {
            let time = Double(candidate.index) * windowSec
            if acceptedTimes.contains(where: { abs($0 - time) < minInterval }) { continue }
            acceptedTimes.append(time)
        }
        acceptedTimes.sort()
        for time in acceptedTimes {
            if time - lastOnsetTime >= minInterval {
                onsets.append(time)
                lastOnsetTime = time
            }
        }
        return onsets
    }

    // MARK: - Ноты из онсетов

    private static func makeNotes(times: [Double], duration: Double,
                                  rng: inout SeededRNG, difficulty: Difficulty) -> [ChartNote] {
        var notes: [ChartNote] = []
        var lastKind: NoteKind? = nil
        var sameKindStreak = 0
        var index = 0
        while index < times.count {
            let time = times[index]
            let nextTime = index + 1 < times.count ? times[index + 1] : duration
            let gap = nextTime - time

            // Hold-нота: на длинном провале после онсета, но не чаще чем каждая ~7-я
            // и не в самом начале трека.
            let wantHold = (gap > 1.7 && notes.count >= 4 && (notes.count % 7 == 3 || gap > 2.6))
                || (gap > 1.3 && notes.count >= 6 && notes.count % 9 == 5)
            if wantHold {
                let hold = min(gap - 0.45, 2.6)
                if hold >= 0.85 {
                    notes.append(ChartNote(id: notes.count, time: time, kind: .hold, holdDuration: hold))
                    lastKind = .hold
                    sameKindStreak = 1
                    index += 1
                    continue
                }
            }

            var kind = pickKind(rng: &rng)
            if kind == lastKind {
                sameKindStreak += 1
                if sameKindStreak >= 3 {
                    // Не даём трём одинаковым подряд — переключаем глаз.
                    kind = (kind == .left) ? .right : (kind == .right ? .left : .both)
                    sameKindStreak = 1
                }
            } else {
                sameKindStreak = 1
            }
            lastKind = kind
            notes.append(ChartNote(id: notes.count, time: time, kind: kind, holdDuration: 0))
            index += 1
        }
        return notes
    }

    private static func pickKind(rng: inout SeededRNG) -> NoteKind {
        let roll = rng.nextDouble()
        if roll < 0.38 { return .left }
        if roll < 0.76 { return .right }
        return .both
    }

    private static func stableHash(_ string: String) -> UInt64 {
        // FNV-1a — стабильный между запусками (в отличие от hashValue).
        var hash: UInt64 = 1469598103934665603
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }
}

/// Детерминированный генератор (SplitMix64).
struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func nextUInt64() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextDouble() -> Double {
        Double(nextUInt64() >> 11) / Double(1 << 53)
    }
}
