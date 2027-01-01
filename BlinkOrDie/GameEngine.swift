import SwiftUI
import AVFoundation
import UIKit

enum GamePhase: Equatable {
    case idle
    case loading
    case countdown
    case playing
    case paused
    case resumeCountdown
    case finished
    case dead
    case failed
}

enum PauseReason {
    case manual
    case faceLost
}

/// Движок игры: плеер, чарт, судейство морганий, жизни, паузы.
/// Все методы вызываются с главного потока.
final class GameEngine: NSObject, ObservableObject, AVAudioPlayerDelegate {

    @Published var phase: GamePhase = .idle
    @Published var loadingMessage: String = ""
    @Published var errorMessage: String = ""
    @Published var countdownValue: Int = 3
    @Published var pauseReason: PauseReason = .manual

    @Published var track: GameTrack? = nil
    @Published var notes: [ChartNote] = []
    @Published var judged: [Int: Judgment] = [:]
    @Published var holdingNoteId: Int? = nil
    @Published var holdProgress: Double = 0
    @Published var holdReleaseSeq: Int = 0   // растёт в момент «дзинь» — можно открывать глаза

    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var score: Int = 0
    @Published var combo: Int = 0
    @Published var maxCombo: Int = 0
    @Published var hearts: Int = 3
    @Published var perfectCount: Int = 0
    @Published var greatCount: Int = 0
    @Published var goodCount: Int = 0
    @Published var missCount: Int = 0

    @Published var lastJudgment: Judgment? = nil
    @Published var judgmentSeq: Int = 0
    @Published var lastHitKind: NoteKind? = nil
    @Published var hitSeq: Int = 0
    @Published var missSeq: Int = 0

    @Published var deathNoteNumber: Int = 0
    @Published var deathPercent: Double = 0
    @Published var isNewRecord: Bool = false

    @Published var tapLeftClosed: Bool = false
    @Published var tapRightClosed: Bool = false

    var difficulty: Difficulty = .normal
    var livesMode: LivesMode = .suddenDeath
    var tapMode: Bool = false

    private weak var settings: Settings?
    private weak var store: Store?
    private weak var tracker: FaceTracker?

    private var player: AVAudioPlayer? = nil
    private var preparedFileURL: URL? = nil
    private var tickTimer: Timer? = nil
    private var lastTick: Date = Date()
    private var phaseTimer: Double = 0
    private var faceLostTimer: Double = 0
    private var playGraceTimer: Double = 0
    private var holdOpenAccumulated: Double = 0
    private var holdStartJudgment: Judgment = .good
    private var resultRecorded: Bool = false
    private var tapPendingWork: DispatchWorkItem? = nil
    private let chime = ChimePlayer()

    var judgedCount: Int { perfectCount + greatCount + goodCount + missCount }

    var accuracy: Double {
        guard judgedCount > 0 else { return 100 }
        let weighted = Double(perfectCount) * Judgment.perfect.accuracyWeight
            + Double(greatCount) * Judgment.great.accuracyWeight
            + Double(goodCount) * Judgment.good.accuracyWeight
        return weighted / Double(judgedCount) * 100
    }

    var rank: String {
        Store.rank(forAccuracy: accuracy, completed: phase == .finished)
    }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    /// Сколько секунд осталось держать текущую hold-ноту (для HUD).
    var holdRemaining: Double {
        guard let id = holdingNoteId,
              let note = notes.first(where: { $0.id == id }) else { return 0 }
        return max(0, note.time + note.holdDuration - currentTime)
    }

    var leftClosedEffective: Bool {
        tapMode ? tapLeftClosed : (tracker?.leftClosed ?? false)
    }
    var rightClosedEffective: Bool {
        tapMode ? tapRightClosed : (tracker?.rightClosed ?? false)
    }
    var bothClosedEffective: Bool { leftClosedEffective && rightClosedEffective }

    func configure(settings: Settings, store: Store, tracker: FaceTracker) {
        self.settings = settings
        self.store = store
        self.tracker = tracker
    }

    // MARK: - Подготовка трека

    func prepare(track: GameTrack, difficulty: Difficulty, livesMode: LivesMode, tapMode: Bool) {
        self.track = track
        self.difficulty = difficulty
        self.livesMode = livesMode
        self.tapMode = tapMode
        resetStats()
        phase = .loading
        loadingMessage = track.isLocal ? "Анализирую бит…" : "Скачиваю превью Apple…"
        startTicking()
        startTrackerIfNeeded()

        if track.isLocal {
            let url = Catalog.importedFileURL(fileName: track.localFileName)
            analyze(fileURL: url, track: track)
        } else {
            Catalog.downloadPreview(track: track) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let url):
                    self.loadingMessage = "Анализирую бит…"
                    self.analyze(fileURL: url, track: track)
                case .failure(let error):
                    self.fail(message: "Не удалось скачать превью: \(error.localizedDescription)")
                }
            }
        }
    }

    private func analyze(fileURL: URL, track: GameTrack) {
        let difficulty = self.difficulty
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ChartAnalyzer.analyze(fileURL: fileURL, trackId: track.id, difficulty: difficulty)
            DispatchQueue.main.async {
                guard let self = self, self.track?.id == track.id, self.phase == .loading else { return }
                self.preparedFileURL = fileURL
                self.notes = result.notes
                self.duration = result.duration
                self.setupPlayer(fileURL: fileURL)
                if self.player == nil {
                    self.fail(message: "Не удалось открыть аудиофайл.")
                    return
                }
                self.beginCountdown()
            }
        }
    }

    private func setupPlayer(fileURL: URL) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Не фатально: звук всё равно может пойти.
        }
        player = try? AVAudioPlayer(contentsOf: fileURL)
        player?.delegate = self
        player?.prepareToPlay()
        if let p = player, p.duration > 0 {
            duration = p.duration
        }
    }

    private func startTrackerIfNeeded() {
        guard let tracker = tracker, let settings = settings else { return }
        tracker.apply(settings: settings)
        tracker.onBlink = { [weak self] event in
            self?.handleBlink(event)
        }
        if !tapMode && FaceTracker.isSupported {
            tracker.start()
        }
    }

    // MARK: - Управление

    func beginCountdown() {
        resetStats()
        player?.stop()
        player?.currentTime = 0
        currentTime = 0
        countdownValue = 3
        phaseTimer = 0
        phase = .countdown
    }

    func restart() {
        guard track != nil, player != nil else { return }
        startTrackerIfNeeded()
        beginCountdown()
    }

    func pauseManually() {
        guard phase == .playing else { return }
        player?.pause()
        pauseReason = .manual
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        countdownValue = 3
        phaseTimer = 0
        phase = .resumeCountdown
    }

    func stop() {
        player?.stop()
        player = nil
        tickTimer?.invalidate()
        tickTimer = nil
        tapPendingWork?.cancel()
        tracker?.onBlink = nil
        tracker?.stop()
        phase = .idle
    }

    private func fail(message: String) {
        errorMessage = message
        phase = .failed
    }

    private func resetStats() {
        judged = [:]
        holdingNoteId = nil
        holdProgress = 0
        score = 0
        combo = 0
        maxCombo = 0
        hearts = 3
        perfectCount = 0
        greatCount = 0
        goodCount = 0
        missCount = 0
        lastJudgment = nil
        deathNoteNumber = 0
        deathPercent = 0
        isNewRecord = false
        resultRecorded = false
        faceLostTimer = 0
        holdOpenAccumulated = 0
        tapLeftClosed = false
        tapRightClosed = false
    }

    // MARK: - Тик

    private func startTicking() {
        tickTimer?.invalidate()
        lastTick = Date()
        // v2: 120 Гц — меньше лаг судейства и HUD.
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(lastTick))
        lastTick = now

        switch phase {
        case .countdown, .resumeCountdown:
            // Без лица отсчёт не идёт (кроме тап-режима).
            if !tapMode && FaceTracker.isSupported && !(tracker?.facePresent ?? false) {
                return
            }
            phaseTimer += dt
            let step: Double = phase == .countdown ? 0.7 : 0.55
            if phaseTimer >= step {
                phaseTimer = 0
                countdownValue -= 1
                if countdownValue <= 0 {
                    phase = .playing
                    playGraceTimer = 1.2
                    faceLostTimer = 0
                    player?.play()
                }
            }
        case .paused:
            if pauseReason == .faceLost && (tracker?.facePresent ?? false) {
                resume()
            }
        case .playing:
            tickPlaying(dt: dt)
        default:
            break
        }
    }

    private func tickPlaying(dt: Double) {
        guard let player = player else { return }
        currentTime = player.currentTime
        if playGraceTimer > 0 { playGraceTimer -= dt }

        // Потеря лица -> пауза.
        if !tapMode && FaceTracker.isSupported && playGraceTimer <= 0 {
            if tracker?.facePresent ?? false {
                faceLostTimer = 0
            } else {
                faceLostTimer += dt
                if faceLostTimer > 0.6 {
                    player.pause()
                    pauseReason = .faceLost
                    phase = .paused
                    return
                }
            }
        }

        // Hold-нота в процессе.
        if let holdId = holdingNoteId, let note = notes.first(where: { $0.id == holdId }) {
            let end = note.time + note.holdDuration
            holdProgress = min(1, max(0, (currentTime - note.time) / max(0.01, note.holdDuration)))
            if currentTime >= end - 0.02 {
                // «Дзинь» ровно в момент конца hold — теперь можно открывать.
                completeHold(note: note)
                if phase != .playing { return }
            } else if currentTime > note.time + 0.30 {
                if bothClosedEffective {
                    // Кратковременные открытия прощаются и «заживают».
                    holdOpenAccumulated = max(0, holdOpenAccumulated - dt * 2)
                } else {
                    holdOpenAccumulated += dt
                    if holdOpenAccumulated > 0.40 {
                        holdingNoteId = nil
                        holdProgress = 0
                        chime.playFail()
                        applyMiss(note: note)
                        if phase != .playing { return }
                    }
                }
            }
        }

        // Пропущенные ноты.
        let window = difficulty.goodWindow
        for note in notes {
            if judged[note.id] != nil { continue }
            if holdingNoteId == note.id { continue }
            if currentTime > note.time + window {
                applyMiss(note: note)
                if phase != .playing { return }
            } else if note.time > currentTime + window {
                break // ноты отсортированы по времени
            }
        }

        // Конец трека.
        if duration > 0 && currentTime >= duration - 0.08 {
            finish()
        }
    }

    // MARK: - Моргания и судейство

    func handleBlink(_ event: BlinkEvent) {
        guard phase == .playing, let player = player else { return }
        if holdingNoteId != nil { return }
        // Событие приходит с задержкой классификации — откатываем время
        // к моменту первого закрытия глаза (event.date), плюс компенсация
        // пайплайна камеры/ARKit из настроек (дефолт +70 мс).
        let delay = Date().timeIntervalSince(event.date)
        let compensation = tapMode ? 0 : (settings?.latencyOffsetMs ?? 70) / 1000.0
        let songTime = player.currentTime - max(0, delay) - compensation
        judge(side: event.side, songTime: songTime)
    }

    private func judge(side: EyeSide, songTime: Double) {
        let window = difficulty.goodWindow
        var best: ChartNote? = nil
        var bestDelta: Double = .greatestFiniteMagnitude
        for note in notes {
            if judged[note.id] != nil { continue }
            if note.time > songTime + window { break }
            let delta = abs(note.time - songTime)
            if delta <= window && delta < bestDelta {
                best = note
                bestDelta = delta
            }
        }
        guard let note = best else {
            // Моргнул вне нот — не наказываем, глазам надо моргать.
            return
        }

        let matches: Bool
        switch note.kind {
        case .left: matches = side == .left
        case .right: matches = side == .right
        case .both, .hold: matches = side == .both
        }

        if !matches {
            applyMiss(note: note)
            return
        }

        let judgment: Judgment
        if bestDelta <= difficulty.perfectWindow {
            judgment = .perfect
        } else if bestDelta <= difficulty.greatWindow {
            judgment = .great
        } else {
            judgment = .good
        }

        if note.kind == .hold {
            holdingNoteId = note.id
            holdProgress = 0
            holdOpenAccumulated = 0
            holdStartJudgment = judgment
            lastJudgment = judgment
            judgmentSeq += 1
            lastHitKind = .hold
            hitSeq += 1
            hapticHit()
            return
        }
        applyHit(note: note, judgment: judgment)
    }

    private func applyHit(note: ChartNote, judgment: Judgment) {
        judged[note.id] = judgment
        combo += 1
        maxCombo = max(maxCombo, combo)
        switch judgment {
        case .perfect: perfectCount += 1
        case .great: greatCount += 1
        case .good: goodCount += 1
        case .miss: break
        }
        let multiplier = 1.0 + Double(min(combo, 100)) / 100.0
        score += Int(Double(judgment.score) * multiplier)
        lastJudgment = judgment
        judgmentSeq += 1
        lastHitKind = note.kind
        hitSeq += 1
        hapticHit()
    }

    private func completeHold(note: ChartNote) {
        holdingNoteId = nil
        holdProgress = 0
        holdReleaseSeq += 1
        chime.playRelease()
        if settings?.haptics ?? true {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        // Бонус за удержание поверх оценки старта.
        score += Int(note.holdDuration * 100)
        applyHit(note: note, judgment: holdStartJudgment)
    }

    private func applyMiss(note: ChartNote) {
        if judged[note.id] != nil { return }
        judged[note.id] = .miss
        missCount += 1
        combo = 0
        lastJudgment = .miss
        judgmentSeq += 1
        missSeq += 1
        hapticMiss()

        switch livesMode {
        case .suddenDeath:
            die(note: note)
        case .hearts:
            hearts -= 1
            if hearts <= 0 {
                die(note: note)
            }
        }
    }

    private func die(note: ChartNote) {
        player?.pause()
        deathNoteNumber = judgedCount
        deathPercent = duration > 0 ? currentTime / duration * 100 : 0
        phase = .dead
        recordResult(completed: false)
        if settings?.haptics ?? true {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func finish() {
        guard phase == .playing else { return }
        // Все оставшиеся ноты (если вдруг есть) — промахи, но без смерти на финише.
        for note in notes where judged[note.id] == nil {
            judged[note.id] = .miss
            missCount += 1
        }
        holdingNoteId = nil
        player?.stop()
        phase = .finished
        recordResult(completed: true)
        if settings?.haptics ?? true {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func recordResult(completed: Bool) {
        guard !resultRecorded, let track = track, let store = store else { return }
        resultRecorded = true
        let previousBest = store.records[track.id]?.bestScore ?? 0
        isNewRecord = score > previousBest && previousBest > 0
        store.recordResult(track: track, score: score, accuracy: accuracy,
                           rank: Store.rank(forAccuracy: accuracy, completed: completed),
                           completed: completed, difficulty: difficulty)
    }

    // MARK: - Тап-режим (тренировка без Face Tracking)

    func tapDown(side: EyeSide) {
        guard tapMode else { return }
        if side == .left && tapLeftClosed { return }
        if side == .right && tapRightClosed { return }
        if side == .left { tapLeftClosed = true }
        if side == .right { tapRightClosed = true }
        if tapLeftClosed && tapRightClosed {
            tapPendingWork?.cancel()
            handleBlink(BlinkEvent(id: UUID(), side: .both, date: Date()))
            return
        }
        tapPendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.tapLeftClosed && self.tapRightClosed { return }
            self.handleBlink(BlinkEvent(id: UUID(), side: side, date: Date()))
        }
        tapPendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func tapUp(side: EyeSide) {
        if side == .left { tapLeftClosed = false }
        if side == .right { tapRightClosed = false }
    }

    // MARK: - Хаптика

    private func hapticHit() {
        guard settings?.haptics ?? true else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func hapticMiss() {
        guard settings?.haptics ?? true else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    // MARK: - AVAudioPlayerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.phase == .playing else { return }
            self.currentTime = self.duration
            self.finish()
        }
    }
}


// MARK: - Синтезированный «дзинь» конца hold-ноты

/// Звук генерируется программно (WAV в памяти), внешних файлов нет.
/// Release: звонкие 1568 Гц + гармоники с экспоненциальным спадом.
/// Fail: короткий низкий тон, если hold отпустили раньше времени.
final class ChimePlayer {
    private var player: AVAudioPlayer? = nil
    private lazy var releaseData: Data = ChimePlayer.makeWav(
        duration: 0.75,
        partials: [(1568, 0.55), (2093, 0.28), (3136, 0.20), (4186, 0.08)],
        decay: 5.5)
    private lazy var failData: Data = ChimePlayer.makeWav(
        duration: 0.22,
        partials: [(220, 0.45), (233, 0.30)],
        decay: 14)

    func playRelease() { play(releaseData) }
    func playFail() { play(failData) }

    private func play(_ data: Data) {
        player?.stop()
        player = try? AVAudioPlayer(data: data)
        player?.volume = 0.85
        player?.prepareToPlay()
        player?.play()
    }

    private static func makeWav(duration: Double,
                                partials: [(Double, Double)],
                                decay: Double) -> Data {
        let sampleRate = 44100
        let frameCount = Int(Double(sampleRate) * duration)
        var samples = Data(capacity: frameCount * 2)
        for i in 0..<frameCount {
            let t = Double(i) / Double(sampleRate)
            let envelope = exp(-t * decay) * min(1, t / 0.004)
            var value = 0.0
            for (freq, amp) in partials {
                value += amp * sin(2 * Double.pi * freq * t)
            }
            let clamped = max(-1.0, min(1.0, value * envelope))
            var intSample = Int16(clamped * 32767)
            withUnsafeBytes(of: &intSample) { samples.append(contentsOf: $0) }
        }
        var wav = Data()
        func appendString(_ string: String) { wav.append(Data(string.utf8)) }
        func appendUInt32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) }
        }
        let dataSize = UInt32(samples.count)
        appendString("RIFF")
        appendUInt32(36 + dataSize)
        appendString("WAVE")
        appendString("fmt ")
        appendUInt32(16)
        appendUInt16(1)                    // PCM
        appendUInt16(1)                    // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2)) // byte rate
        appendUInt16(2)                    // block align
        appendUInt16(16)                   // bits per sample
        appendString("data")
        appendUInt32(dataSize)
        wav.append(samples)
        return wav
    }
}
