import SwiftUI

// MARK: - Базовые типы игры

enum EyeSide: String, Codable {
    case left
    case right
    case both
}

enum NoteKind: String, Codable {
    case left   // голубой — моргнуть левым
    case right  // розовый — моргнуть правым
    case both   // жёлтый — моргнуть обоими
    case hold   // зелёный — зажмуриться и держать

    var color: Color {
        switch self {
        case .left: return Color(red: 0.20, green: 0.75, blue: 1.00)
        case .right: return Color(red: 1.00, green: 0.30, blue: 0.65)
        case .both: return Color(red: 1.00, green: 0.85, blue: 0.20)
        case .hold: return Color(red: 0.25, green: 1.00, blue: 0.55)
        }
    }

    var title: String {
        switch self {
        case .left: return "Левый глаз"
        case .right: return "Правый глаз"
        case .both: return "Оба глаза"
        case .hold: return "Держи зажмурившись"
        }
    }
}

struct ChartNote: Identifiable {
    let id: Int
    let time: Double        // секунда в треке
    let kind: NoteKind
    let holdDuration: Double // >0 только для .hold
}

enum Judgment: String {
    case perfect = "PERFECT"
    case great = "GREAT"
    case good = "GOOD"
    case miss = "MISS"

    var score: Int {
        switch self {
        case .perfect: return 300
        case .great: return 200
        case .good: return 100
        case .miss: return 0
        }
    }

    var accuracyWeight: Double {
        switch self {
        case .perfect: return 1.0
        case .great: return 0.8
        case .good: return 0.5
        case .miss: return 0.0
        }
    }

    var color: Color {
        switch self {
        case .perfect: return Color(red: 0.35, green: 0.95, blue: 1.0)
        case .great: return Color(red: 0.35, green: 1.0, blue: 0.55)
        case .good: return Color(red: 1.0, green: 0.85, blue: 0.25)
        case .miss: return Color(red: 1.0, green: 0.25, blue: 0.30)
        }
    }
}

enum Difficulty: String, CaseIterable, Identifiable {
    case easy = "Лёгкая"
    case normal = "Нормальная"
    case hardcore = "Хардкор"

    var id: String { rawValue }

    /// За сколько секунд нота долетает от горизонта до линии попадания.
    /// v2: +~50% к v1 — ноты видны издалека и не появляются резко
    /// (окна попадания при этом не изменились, легче не стало).
    var approachTime: Double {
        switch self {
        case .easy: return 4.0
        case .normal: return 3.4
        case .hardcore: return 2.7
        }
    }

    /// Минимальный интервал между нотами в чарте.
    var minNoteInterval: Double {
        switch self {
        case .easy: return 0.70
        case .normal: return 0.48
        case .hardcore: return 0.34
        }
    }

    /// Окна попадания (секунды от точного времени ноты).
    var perfectWindow: Double {
        switch self {
        case .easy: return 0.10
        case .normal: return 0.08
        case .hardcore: return 0.06
        }
    }
    var greatWindow: Double {
        switch self {
        case .easy: return 0.18
        case .normal: return 0.14
        case .hardcore: return 0.11
        }
    }
    var goodWindow: Double {
        switch self {
        case .easy: return 0.27
        case .normal: return 0.22
        case .hardcore: return 0.17
        }
    }

    /// Доля онсетов, которые реально становятся нотами (плотность чарта).
    var density: Double {
        switch self {
        case .easy: return 0.55
        case .normal: return 0.8
        case .hardcore: return 1.0
        }
    }
}

enum LivesMode: String, CaseIterable, Identifiable {
    case suddenDeath = "Хардкор: 1 промах = смерть"
    case hearts = "3 сердца"

    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .suddenDeath: return "1 промах = смерть"
        case .hearts: return "3 сердца"
        }
    }
}

// MARK: - Треки

struct GameTrack: Identifiable, Codable, Equatable {
    var id: String            // itunes-<trackId> или local-<uuid>
    var title: String
    var artist: String
    var album: String
    var artworkURL: String    // может быть пустой
    var previewURL: String    // iTunes preview (30 сек), пустая для локальных
    var localFileName: String // имя файла в Documents/ImportedTracks, пустое для iTunes
    var durationSec: Double   // 0 если неизвестно
    var isLocal: Bool { !localFileName.isEmpty }
}

struct TrackRecord: Codable {
    var trackId: String
    var title: String
    var artist: String
    var bestScore: Int
    var bestAccuracy: Double
    var bestRank: String
    var completed: Bool
    var plays: Int
}

struct HistoryEntry: Codable, Identifiable {
    var id: String
    var date: Date
    var title: String
    var artist: String
    var score: Int
    var accuracy: Double
    var rank: String
    var completed: Bool
    var difficulty: String
}

// MARK: - Настройки

final class Settings: ObservableObject {
    @Published var sensitivity: Double { didSet { save() } }   // порог закрытия глаза 0.30...0.80
    @Published var swapEyes: Bool { didSet { save() } }
    @Published var showCameraPreview: Bool { didSet { save() } }
    @Published var haptics: Bool { didSet { save() } }
    @Published var livesModeRaw: String { didSet { save() } }
    @Published var difficultyRaw: String { didSet { save() } }
    @Published var tapMode: Bool { didSet { save() } }         // тренировочный режим тапами
    @Published var latencyOffsetMs: Double { didSet { save() } } // компенсация задержки камеры/ARKit

    var livesMode: LivesMode { LivesMode(rawValue: livesModeRaw) ?? .suddenDeath }
    var difficulty: Difficulty { Difficulty(rawValue: difficultyRaw) ?? .normal }

    init() {
        let d = UserDefaults.standard
        let sens = d.double(forKey: "bod.sensitivity")
        sensitivity = sens == 0 ? 0.52 : sens
        // Миграция v1 -> v2: в v1 глаза засчитывались инвертированно
        // (левый как правый). В v2 маппинг исправлен в FaceTracker, поэтому
        // при первом запуске принудительно сбрасываем swapEyes в false
        // независимо от сохранённого значения — иначе у тех, кто в v1
        // включил тумблер как костыль, инверсия вернулась бы обратно.
        if d.integer(forKey: "bod.settingsVersion") < 2 {
            swapEyes = false
            d.set(false, forKey: "bod.swapEyes")
            d.set(2, forKey: "bod.settingsVersion")
        } else {
            swapEyes = d.bool(forKey: "bod.swapEyes")
        }
        // Дефолт +70 мс: кадр TrueDepth + ARKit доставляют моргание
        // примерно на столько позже реального закрытия глаза.
        latencyOffsetMs = d.object(forKey: "bod.latencyOffsetMs") == nil
            ? 70 : d.double(forKey: "bod.latencyOffsetMs")
        showCameraPreview = d.object(forKey: "bod.showPreview") == nil ? true : d.bool(forKey: "bod.showPreview")
        haptics = d.object(forKey: "bod.haptics") == nil ? true : d.bool(forKey: "bod.haptics")
        livesModeRaw = d.string(forKey: "bod.livesMode") ?? LivesMode.suddenDeath.rawValue
        difficultyRaw = d.string(forKey: "bod.difficulty") ?? Difficulty.normal.rawValue
        tapMode = d.bool(forKey: "bod.tapMode")
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(sensitivity, forKey: "bod.sensitivity")
        d.set(swapEyes, forKey: "bod.swapEyes")
        d.set(showCameraPreview, forKey: "bod.showPreview")
        d.set(haptics, forKey: "bod.haptics")
        d.set(livesModeRaw, forKey: "bod.livesMode")
        d.set(difficultyRaw, forKey: "bod.difficulty")
        d.set(tapMode, forKey: "bod.tapMode")
        d.set(latencyOffsetMs, forKey: "bod.latencyOffsetMs")
    }
}

// MARK: - Хранилище рекордов / истории / своих треков

final class Store: ObservableObject {
    @Published var records: [String: TrackRecord] = [:]
    @Published var history: [HistoryEntry] = []
    @Published var importedTracks: [GameTrack] = []

    init() {
        load()
    }

    private func load() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "bod.records"),
           let decoded = try? JSONDecoder().decode([String: TrackRecord].self, from: data) {
            records = decoded
        }
        if let data = d.data(forKey: "bod.history"),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            history = decoded
        }
        if let data = d.data(forKey: "bod.imported"),
           let decoded = try? JSONDecoder().decode([GameTrack].self, from: data) {
            // Оставляем только те, чьи файлы реально на месте.
            importedTracks = decoded.filter { track in
                FileManager.default.fileExists(atPath: Catalog.importedFileURL(fileName: track.localFileName).path)
            }
        }
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(records) { d.set(data, forKey: "bod.records") }
        if let data = try? JSONEncoder().encode(history) { d.set(data, forKey: "bod.history") }
        if let data = try? JSONEncoder().encode(importedTracks) { d.set(data, forKey: "bod.imported") }
    }

    func addImported(_ track: GameTrack) {
        importedTracks.removeAll { $0.id == track.id }
        importedTracks.insert(track, at: 0)
        persist()
    }

    func removeImported(_ track: GameTrack) {
        importedTracks.removeAll { $0.id == track.id }
        try? FileManager.default.removeItem(at: Catalog.importedFileURL(fileName: track.localFileName))
        persist()
    }

    func recordResult(track: GameTrack, score: Int, accuracy: Double, rank: String,
                      completed: Bool, difficulty: Difficulty) {
        var rec = records[track.id] ?? TrackRecord(
            trackId: track.id, title: track.title, artist: track.artist,
            bestScore: 0, bestAccuracy: 0, bestRank: "-", completed: false, plays: 0)
        rec.plays += 1
        if score > rec.bestScore {
            rec.bestScore = score
            rec.bestAccuracy = accuracy
            rec.bestRank = rank
        }
        if completed { rec.completed = true }
        records[track.id] = rec

        let entry = HistoryEntry(
            id: UUID().uuidString, date: Date(), title: track.title, artist: track.artist,
            score: score, accuracy: accuracy, rank: rank, completed: completed,
            difficulty: difficulty.rawValue)
        history.insert(entry, at: 0)
        if history.count > 30 { history = Array(history.prefix(30)) }
        persist()
    }

    static func rank(forAccuracy accuracy: Double, completed: Bool) -> String {
        if !completed && accuracy < 50 { return "D" }
        switch accuracy {
        case 95...: return "S"
        case 90...: return "A"
        case 80...: return "B"
        case 65...: return "C"
        default: return "D"
        }
    }
}

// MARK: - Цвета темы

enum Theme {
    static let background = Color(red: 0.04, green: 0.02, blue: 0.10)
    static let panel = Color(red: 0.10, green: 0.07, blue: 0.20)
    static let panelStroke = Color(red: 0.35, green: 0.25, blue: 0.65)
    static let leftEye = Color(red: 0.20, green: 0.75, blue: 1.00)
    static let rightEye = Color(red: 1.00, green: 0.30, blue: 0.65)
    static let accent = Color(red: 0.65, green: 0.35, blue: 1.00)
}

func formatTime(_ seconds: Double) -> String {
    if seconds <= 0 || seconds.isNaN { return "0:00" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}
