import Foundation
import AVFoundation

/// Каталог реальных песен через публичный iTunes Search API (без ключа).
/// Играются официальные 30-секундные превью Apple (previewUrl).
/// Полные песни — только свои файлы, импортированные пользователем.
enum Catalog {

    static let artists: [String] = [
        "onda andar",
        "Nirvana",
        "Weezer",
        "Travis Scott",
        "Lil Tecca",
        "MORGENSHTERN",
        "LIDA",
    ]

    private struct ITunesResponse: Decodable {
        let results: [ITunesItem]
    }

    private struct ITunesItem: Decodable {
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
        let previewUrl: String?
        let trackTimeMillis: Int?
    }

    /// Поиск треков. Сначала российский каталог (там есть onda andar / LIDA /
    /// MORGENSHTERN), если пусто — глобальный.
    static func search(term: String, limit: Int = 40,
                       completion: @escaping (Result<[GameTrack], Error>) -> Void) {
        search(term: term, limit: limit, country: "RU") { result in
            switch result {
            case .success(let tracks) where !tracks.isEmpty:
                completion(.success(tracks))
            default:
                search(term: term, limit: limit, country: nil, completion: completion)
            }
        }
    }

    private static func search(term: String, limit: Int, country: String?,
                               completion: @escaping (Result<[GameTrack], Error>) -> Void) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/search"
        var items = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if let country = country {
            items.append(URLQueryItem(name: "country", value: country))
        }
        components.queryItems = items
        guard let url = components.url else {
            completion(.failure(NSError(domain: "Catalog", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "Не удалось собрать запрос к iTunes."])))
            return
        }
        let task = URLSession.shared.dataTask(with: url) { data, _, error in
            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let data = data,
                  let decoded = try? JSONDecoder().decode(ITunesResponse.self, from: data) else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "Catalog", code: 2,
                                                userInfo: [NSLocalizedDescriptionKey: "iTunes вернул непонятный ответ."])))
                }
                return
            }
            var seen = Set<String>()
            var tracks: [GameTrack] = []
            for item in decoded.results {
                guard let preview = item.previewUrl, !preview.isEmpty,
                      let title = item.trackName, let artist = item.artistName else { continue }
                let key = "\(artist.lowercased())|\(title.lowercased())"
                if seen.contains(key) { continue }
                seen.insert(key)
                let artwork = (item.artworkUrl100 ?? "")
                    .replacingOccurrences(of: "100x100bb", with: "600x600bb")
                let track = GameTrack(
                    id: "itunes-\(item.trackId ?? abs(key.hashValue % 100000000))",
                    title: title,
                    artist: artist,
                    album: item.collectionName ?? "",
                    artworkURL: artwork,
                    previewURL: preview,
                    localFileName: "",
                    durationSec: 30)
                tracks.append(track)
            }
            DispatchQueue.main.async { completion(.success(tracks)) }
        }
        task.resume()
    }

    // MARK: - Скачивание превью во временный файл (для анализа бита и игры)

    static func downloadPreview(track: GameTrack,
                                completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = URL(string: track.previewURL) else {
            completion(.failure(NSError(domain: "Catalog", code: 3,
                                        userInfo: [NSLocalizedDescriptionKey: "У трека нет превью."])))
            return
        }
        let task = URLSession.shared.downloadTask(with: url) { tempURL, _, error in
            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let tempURL = tempURL else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "Catalog", code: 4,
                                                userInfo: [NSLocalizedDescriptionKey: "Превью не скачалось."])))
                }
                return
            }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("preview-\(track.id).m4a")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: tempURL, to: dest)
                DispatchQueue.main.async { completion(.success(dest)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
        task.resume()
    }

    // MARK: - Свои файлы

    static func importedDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("ImportedTracks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func importedFileURL(fileName: String) -> URL {
        importedDirectory().appendingPathComponent(fileName)
    }

    /// Копирует выбранный пользователем аудиофайл в контейнер приложения.
    static func importFile(from sourceURL: URL) throws -> GameTrack {
        let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension.lowercased()
        let fileName = "\(UUID().uuidString).\(ext)"
        let dest = importedFileURL(fileName: fileName)
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: sourceURL, to: dest)

        var title = sourceURL.deletingPathExtension().lastPathComponent
        var artist = "Мой файл"
        var duration: Double = 0
        if let player = try? AVAudioPlayer(contentsOf: dest) {
            duration = player.duration
        }
        // Пытаемся вытащить название/артиста из тегов.
        let asset = AVURLAsset(url: dest)
        for item in asset.commonMetadata {
            guard let key = item.commonKey else { continue }
            if key == .commonKeyTitle, let value = item.stringValue, !value.isEmpty {
                title = value
            }
            if key == .commonKeyArtist, let value = item.stringValue, !value.isEmpty {
                artist = value
            }
        }
        return GameTrack(
            id: "local-\(fileName)",
            title: title,
            artist: artist,
            album: "Импортированный файл",
            artworkURL: "",
            previewURL: "",
            localFileName: fileName,
            durationSec: duration)
    }
}
