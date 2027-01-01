import SwiftUI
import UniformTypeIdentifiers

// MARK: - Главный экран

struct HomeView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var store: Store
    @ObservedObject var tracker: FaceTracker

    @State private var showSettings = false
    @State private var showCalibration = false
    @State private var showImporter = false
    @State private var importError: String? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        if !FaceTracker.isSupported {
                            unsupportedBanner
                        }
                        rulesPanel
                        artistsSection
                        searchLink
                        myTracksSection
                        if !store.history.isEmpty {
                            recordsLink
                        }
                        footerNote
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showCalibration = true
                    } label: {
                        Image(systemName: "eye")
                            .foregroundColor(Theme.leftEye)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
            }
            .toolbarBackground(Theme.background, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView(settings: settings, tracker: tracker)
            }
            .sheet(isPresented: $showCalibration) {
                CalibrationView(settings: settings, tracker: tracker)
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.audio, .mp3, .mpeg4Audio],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        do {
                            let track = try Catalog.importFile(from: url)
                            store.addImported(track)
                        } catch {
                            importError = "Не удалось импортировать файл: \(error.localizedDescription)"
                        }
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert("Импорт", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } })) {
                Button("ОК", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(spacing: 10) {
            AnimatedEyesView()
                .padding(.top, 8)
            Text("BLINK OR DIE")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .shadow(color: Theme.accent.opacity(0.9), radius: 14)
            Text("Моргай в ритм. Не моргнул вовремя — умер.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Label(settings.livesMode.shortTitle, systemImage: "heart.fill")
                Text("·")
                Text(settings.difficulty.rawValue)
                if settings.tapMode {
                    Text("·")
                    Label("Тап-режим", systemImage: "hand.tap.fill")
                }
            }
            .font(.caption)
            .foregroundColor(Theme.accent)
        }
    }

    private var unsupportedBanner: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                Label("Face Tracking недоступен", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                Text("Для считывания морганий нужна фронтальная камера TrueDepth (Face ID). На этом устройстве играй в тренировочном режиме: тапай по левой/правой половине экрана вместо морганий.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.8))
                Toggle("Тренировочный режим тапами", isOn: $settings.tapMode)
                    .tint(Theme.accent)
                    .foregroundColor(.white)
            }
        }
    }

    private var rulesPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                Text("Как играть")
                    .font(.headline)
                    .foregroundColor(.white)
                NoteLegendView()
                Text("Ноты летят к линии внизу. Моргни нужным глазом ровно когда нота на линии. В хардкор-режиме один промах — и ты умер. Между нотами моргать можно свободно.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.7))
                Button {
                    showCalibration = true
                } label: {
                    Label("Проверить глаза (калибровка)", systemImage: "eye.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(Theme.leftEye)
                }
            }
        }
    }

    private var artistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Артисты")
                .font(.title3.bold())
                .foregroundColor(.white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Catalog.artists, id: \.self) { artist in
                    NavigationLink {
                        ArtistTracksView(artist: artist, settings: settings, store: store, tracker: tracker)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "music.mic")
                                .foregroundColor(Theme.rightEye)
                            Text(artist)
                                .font(.headline)
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.4))
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Theme.panel)
                                .overlay(RoundedRectangle(cornerRadius: 16)
                                    .stroke(Theme.panelStroke.opacity(0.6), lineWidth: 1))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Реальные треки из каталога Apple Music. Играются официальные 30-секундные превью Apple — полные песни целиком только из своих файлов ниже.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.5))
        }
    }

    private var searchLink: some View {
        NavigationLink {
            SearchView(settings: settings, store: store, tracker: tracker)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.6))
                Text("Найти любую песню в iTunes…")
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
        }
        .buttonStyle(.plain)
    }

    private var myTracksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Мои песни")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Spacer()
                Button {
                    showImporter = true
                } label: {
                    Label("Импорт MP3/M4A", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(NoteKind.hold.color)
                }
            }
            if store.importedTracks.isEmpty {
                Text("Добавь свой MP3 или M4A из Файлов — песня будет играть целиком, чарт построится по её биту.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.55))
            } else {
                ForEach(store.importedTracks) { track in
                    HStack(spacing: 8) {
                        NavigationLink {
                            PreGameView(track: track, settings: settings, store: store, tracker: tracker)
                        } label: {
                            TrackRow(track: track, record: store.records[track.id])
                        }
                        .buttonStyle(.plain)
                        Button {
                            store.removeImported(track)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.white.opacity(0.4))
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
                }
            }
        }
    }

    private var recordsLink: some View {
        NavigationLink {
            RecordsView(store: store)
        } label: {
            HStack {
                Image(systemName: "trophy.fill")
                    .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                Text("Рекорды и история")
                    .font(.headline)
                    .foregroundColor(.white)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.4))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
        }
        .buttonStyle(.plain)
    }

    private var footerNote: some View {
        Text("Камера используется только для считывания морганий на устройстве. Видео никуда не отправляется.")
            .font(.caption2)
            .foregroundColor(.white.opacity(0.4))
            .multilineTextAlignment(.center)
    }
}

// MARK: - Треки артиста

struct ArtistTracksView: View {
    var artist: String
    @ObservedObject var settings: Settings
    @ObservedObject var store: Store
    @ObservedObject var tracker: FaceTracker

    @State private var tracks: [GameTrack] = []
    @State private var loading = true
    @State private var errorText: String? = nil

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if loading {
                VStack(spacing: 14) {
                    ProgressView()
                        .tint(Theme.accent)
                    Text("Загружаю треки \(artist) из iTunes…")
                        .foregroundColor(.white.opacity(0.7))
                }
            } else if let errorText = errorText {
                VStack(spacing: 14) {
                    Text(errorText)
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                    NeonButton(title: "Повторить", systemImage: "arrow.clockwise") { load() }
                        .padding(.horizontal, 40)
                }
                .padding()
            } else if tracks.isEmpty {
                Text("Треков с превью не нашлось.")
                    .foregroundColor(.white.opacity(0.7))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(tracks) { track in
                            NavigationLink {
                                PreGameView(track: track, settings: settings, store: store, tracker: tracker)
                            } label: {
                                TrackRow(track: track, record: store.records[track.id])
                                    .padding(.horizontal, 12)
                                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
        }
        .navigationTitle(artist)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .onAppear { if tracks.isEmpty { load() } }
    }

    private func load() {
        loading = true
        errorText = nil
        Catalog.search(term: artist, limit: 40) { result in
            loading = false
            switch result {
            case .success(let found):
                // Сначала треки именно этого артиста.
                tracks = found.sorted {
                    let aMatch = $0.artist.lowercased().contains(artist.lowercased()) ? 0 : 1
                    let bMatch = $1.artist.lowercased().contains(artist.lowercased()) ? 0 : 1
                    return aMatch < bMatch
                }
            case .failure(let error):
                errorText = "Не удалось загрузить каталог: \(error.localizedDescription)\nПроверь интернет."
            }
        }
    }
}

// MARK: - Поиск

struct SearchView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var store: Store
    @ObservedObject var tracker: FaceTracker

    @State private var query: String = ""
    @State private var tracks: [GameTrack] = []
    @State private var loading = false
    @State private var errorText: String? = nil
    @State private var searched = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    TextField("Артист или песня", text: $query)
                        .textFieldStyle(.plain)
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { runSearch() }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
                    Button("Найти") { runSearch() }
                        .font(.headline)
                        .foregroundColor(Theme.accent)
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || loading)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                if loading {
                    Spacer()
                    ProgressView().tint(Theme.accent)
                    Text("Ищу в iTunes…").foregroundColor(.white.opacity(0.7))
                    Spacer()
                } else if let errorText = errorText {
                    Spacer()
                    Text(errorText)
                        .foregroundColor(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding()
                    Spacer()
                } else if searched && tracks.isEmpty {
                    Spacer()
                    Text("Ничего с превью не нашлось.")
                        .foregroundColor(.white.opacity(0.7))
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(tracks) { track in
                                NavigationLink {
                                    PreGameView(track: track, settings: settings, store: store, tracker: tracker)
                                } label: {
                                    TrackRow(track: track, record: store.records[track.id])
                                        .padding(.horizontal, 12)
                                        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(18)
                    }
                }
            }
        }
        .navigationTitle("Поиск песни")
        .toolbarBackground(Theme.background, for: .navigationBar)
    }

    private func runSearch() {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        loading = true
        errorText = nil
        searched = true
        Catalog.search(term: term, limit: 40) { result in
            loading = false
            switch result {
            case .success(let found): tracks = found
            case .failure(let error):
                errorText = "Ошибка поиска: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Экран перед игрой

struct PreGameView: View {
    var track: GameTrack
    @ObservedObject var settings: Settings
    @ObservedObject var store: Store
    @ObservedObject var tracker: FaceTracker

    @State private var difficulty: Difficulty = .normal
    @State private var livesMode: LivesMode = .suddenDeath
    @State private var showGame = false
    @State private var showCalibration = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    ArtworkView(urlString: track.artworkURL, size: 190)
                        .shadow(color: Theme.accent.opacity(0.6), radius: 20)
                        .padding(.top, 10)
                    VStack(spacing: 5) {
                        Text(track.title)
                            .font(.title2.bold())
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                        Text(track.artist)
                            .font(.headline)
                            .foregroundColor(.white.opacity(0.65))
                        Text(track.isLocal
                             ? "Полная песня из твоего файла · \(formatTime(track.durationSec))"
                             : "30 сек превью Apple")
                            .font(.caption)
                            .foregroundColor(track.isLocal ? NoteKind.hold.color : .white.opacity(0.5))
                        if let record = store.records[track.id] {
                            Text("Рекорд: \(record.bestScore) · точность \(Int(record.bestAccuracy))% · ранг \(record.bestRank)\(record.completed ? " · пройден" : "")")
                                .font(.caption)
                                .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                        }
                    }

                    Panel {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Сложность")
                                .font(.headline)
                                .foregroundColor(.white)
                            Picker("Сложность", selection: $difficulty) {
                                ForEach(Difficulty.allCases) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            Text("Режим жизней")
                                .font(.headline)
                                .foregroundColor(.white)
                            Picker("Режим жизней", selection: $livesMode) {
                                ForEach(LivesMode.allCases) { item in
                                    Text(item.shortTitle).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)
                            if livesMode == .suddenDeath {
                                Label("Один промах или не тот глаз — мгновенная смерть.", systemImage: "skull.fill")
                                    .font(.caption)
                                    .foregroundColor(Color(red: 1, green: 0.35, blue: 0.4))
                            }
                            Toggle("Тренировочный режим тапами", isOn: $settings.tapMode)
                                .tint(Theme.accent)
                                .foregroundColor(.white)
                                .font(.subheadline)
                        }
                    }

                    if !settings.tapMode && FaceTracker.isSupported {
                        Button {
                            showCalibration = true
                        } label: {
                            Label("Проверить глаза перед стартом", systemImage: "eye.fill")
                                .font(.subheadline.bold())
                                .foregroundColor(Theme.leftEye)
                        }
                    }
                    if !FaceTracker.isSupported && !settings.tapMode {
                        Text("Face Tracking недоступен на этом устройстве — включи тап-режим выше.")
                            .font(.caption)
                            .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                            .multilineTextAlignment(.center)
                    }

                    NeonButton(title: "ИГРАТЬ", systemImage: "play.fill", color: Theme.rightEye) {
                        settings.difficultyRaw = difficulty.rawValue
                        settings.livesModeRaw = livesMode.rawValue
                        showGame = true
                    }
                    .disabled(!FaceTracker.isSupported && !settings.tapMode)
                    .opacity((!FaceTracker.isSupported && !settings.tapMode) ? 0.4 : 1)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
        }
        .navigationTitle("Трек")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .onAppear {
            difficulty = settings.difficulty
            livesMode = settings.livesMode
        }
        .sheet(isPresented: $showCalibration) {
            CalibrationView(settings: settings, tracker: tracker)
        }
        .fullScreenCover(isPresented: $showGame) {
            GameView(track: track, difficulty: difficulty, livesMode: livesMode,
                     tapMode: settings.tapMode, settings: settings, store: store,
                     tracker: tracker) {
                showGame = false
            }
        }
    }
}

// MARK: - Настройки

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var tracker: FaceTracker
    @Environment(\.dismiss) private var dismiss
    @State private var showCalibration = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        Panel {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Моргания")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Чувствительность")
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text(sensitivityLabel)
                                            .font(.caption)
                                            .foregroundColor(Theme.accent)
                                    }
                                    Slider(value: $settings.sensitivity, in: 0.30...0.80, step: 0.01)
                                        .tint(Theme.accent)
                                    HStack {
                                        Text("Лёгкое прикрытие")
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.5))
                                        Spacer()
                                        Text("Плотно зажмуриться")
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.5))
                                    }
                                }
                                Toggle("Поменять глаза местами", isOn: $settings.swapEyes)
                                    .tint(Theme.accent)
                                    .foregroundColor(.white)
                                Text("В v2 глаза исправлены: левый засчитывается как левый. Тумблер нужен, только если на калибровке всё равно наоборот.")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.55))
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Компенсация задержки")
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text("\(Int(settings.latencyOffsetMs)) мс")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(Theme.accent)
                                    }
                                    Slider(value: $settings.latencyOffsetMs,
                                           in: -200...200, step: 10)
                                        .tint(Theme.accent)
                                    Text("Моргнул в такт, а засчиталось поздно (MISS) — увеличь. Засчитывает раньше бита — уменьши.")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.55))
                                }
                                Button {
                                    showCalibration = true
                                } label: {
                                    Label("Калибровка глаз", systemImage: "eye.fill")
                                        .font(.subheadline.bold())
                                        .foregroundColor(Theme.leftEye)
                                }
                            }
                        }

                        Panel {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Игра")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Сложность по умолчанию")
                                        .foregroundColor(.white)
                                    Picker("Сложность", selection: Binding(
                                        get: { settings.difficulty },
                                        set: { settings.difficultyRaw = $0.rawValue })) {
                                        ForEach(Difficulty.allCases) { item in
                                            Text(item.rawValue).tag(item)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Режим жизней по умолчанию")
                                        .foregroundColor(.white)
                                    Picker("Режим жизней", selection: Binding(
                                        get: { settings.livesMode },
                                        set: { settings.livesModeRaw = $0.rawValue })) {
                                        ForEach(LivesMode.allCases) { item in
                                            Text(item.shortTitle).tag(item)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }
                                Toggle("Превью камеры в углу", isOn: $settings.showCameraPreview)
                                    .tint(Theme.accent)
                                    .foregroundColor(.white)
                                Toggle("Вибрация", isOn: $settings.haptics)
                                    .tint(Theme.accent)
                                    .foregroundColor(.white)
                                Toggle("Тренировочный режим тапами", isOn: $settings.tapMode)
                                    .tint(Theme.accent)
                                    .foregroundColor(.white)
                            }
                        }

                        Text("BLINK OR DIE 2.0.0 · Моргания считываются ARKit Face Tracking прямо на устройстве.")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.4))
                            .multilineTextAlignment(.center)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Настройки")
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Готово") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
            .sheet(isPresented: $showCalibration) {
                CalibrationView(settings: settings, tracker: tracker)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sensitivityLabel: String {
        switch settings.sensitivity {
        case ..<0.42: return "очень чувствительно"
        case ..<0.55: return "нормально"
        case ..<0.68: return "плотнее"
        default: return "очень плотно"
        }
    }
}

// MARK: - Калибровка

struct CalibrationView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var tracker: FaceTracker
    @Environment(\.dismiss) private var dismiss

    @State private var testStep: Int = 0 // 0 левый, 1 правый, 2 оба, 3 готово
    @State private var hint: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        if !FaceTracker.isSupported {
                            Panel {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("Face Tracking недоступен", systemImage: "exclamationmark.triangle.fill")
                                        .font(.headline)
                                        .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                                    Text("На этом устройстве нет камеры TrueDepth, поэтому моргания считывать нечем. Играй в тренировочном режиме тапами по половинам экрана.")
                                        .foregroundColor(.white.opacity(0.8))
                                }
                            }
                        } else {
                            ZStack(alignment: .bottom) {
                                FacePreviewView(tracker: tracker)
                                    .frame(height: 250)
                                    .clipShape(RoundedRectangle(cornerRadius: 20))
                                    .overlay(RoundedRectangle(cornerRadius: 20)
                                        .stroke(tracker.facePresent ? NoteKind.hold.color : Color.red,
                                                lineWidth: 2))
                                Text(tracker.facePresent ? "Лицо найдено" : "Покажи лицо камере")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.black.opacity(0.6)))
                                    .padding(.bottom, 10)
                            }

                            HStack(spacing: 40) {
                                VStack(spacing: 8) {
                                    EyeView(color: Theme.leftEye, closedAmount: tracker.leftValue, size: 96)
                                    Text("Левый")
                                        .font(.caption.bold())
                                        .foregroundColor(Theme.leftEye)
                                    valueBar(value: tracker.leftValue, color: Theme.leftEye)
                                }
                                VStack(spacing: 8) {
                                    EyeView(color: Theme.rightEye, closedAmount: tracker.rightValue, size: 96)
                                    Text("Правый")
                                        .font(.caption.bold())
                                        .foregroundColor(Theme.rightEye)
                                    valueBar(value: tracker.rightValue, color: Theme.rightEye)
                                }
                            }

                            Panel {
                                VStack(spacing: 12) {
                                    Text(testTitle)
                                        .font(.headline)
                                        .foregroundColor(.white)
                                        .multilineTextAlignment(.center)
                                    if !hint.isEmpty {
                                        Text(hint)
                                            .font(.caption)
                                            .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                                            .multilineTextAlignment(.center)
                                    }
                                    HStack(spacing: 8) {
                                        ForEach(0..<3, id: \.self) { i in
                                            Circle()
                                                .fill(testStep > i ? NoteKind.hold.color : Color.white.opacity(0.25))
                                                .frame(width: 10, height: 10)
                                        }
                                    }
                                    if testStep >= 3 {
                                        NeonButton(title: "Всё работает!", systemImage: "checkmark") {
                                            dismiss()
                                        }
                                    } else {
                                        Button("Начать тест заново") {
                                            testStep = 0
                                            hint = ""
                                        }
                                        .font(.subheadline)
                                        .foregroundColor(Theme.accent)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }

                            Panel {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text("Чувствительность")
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text(String(format: "%.2f", settings.sensitivity))
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(Theme.accent)
                                    }
                                    Slider(value: $settings.sensitivity, in: 0.30...0.80, step: 0.01)
                                        .tint(Theme.accent)
                                    Toggle("Поменять глаза местами", isOn: $settings.swapEyes)
                                        .tint(Theme.accent)
                                        .foregroundColor(.white)
                                    Text("Левый глаз должен закрывать левый индикатор. Если наоборот — переключи этот тумблер.")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.55))
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Калибровка глаз")
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Готово") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            tracker.apply(settings: settings)
            tracker.start()
        }
        .onDisappear {
            tracker.stop()
        }
        .onChange(of: settings.sensitivity) { _, _ in
            tracker.apply(settings: settings)
        }
        .onChange(of: settings.swapEyes) { _, _ in
            tracker.apply(settings: settings)
        }
        .onChange(of: tracker.lastEvent?.id) { _, _ in
            guard let event = tracker.lastEvent else { return }
            handleTestEvent(event.side)
        }
    }

    private var testTitle: String {
        switch testStep {
        case 0: return "Тест: моргни ЛЕВЫМ глазом"
        case 1: return "Отлично! Теперь моргни ПРАВЫМ глазом"
        case 2: return "И теперь моргни ОБОИМИ глазами"
        default: return "Готово — глаза считываются правильно"
        }
    }

    private func handleTestEvent(_ side: EyeSide) {
        switch testStep {
        case 0:
            if side == .left { testStep = 1; hint = "" }
            else if side == .right { hint = "Считался правый глаз. Если моргал левым — переключи «Поменять глаза местами» ниже." }
            else { hint = "Считались оба глаза. Попробуй подмигнуть только левым, второй держи открытым." }
        case 1:
            if side == .right { testStep = 2; hint = "" }
            else if side == .left { hint = "Считался левый глаз. Если моргал правым — переключи «Поменять глаза местами»." }
            else { hint = "Считались оба глаза. Подмигни только правым." }
        case 2:
            if side == .both { testStep = 3; hint = "" }
            else { hint = "Считался один глаз. Моргни обоими одновременно." }
        default:
            break
        }
    }

    private func valueBar(value: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(color)
                    .frame(width: geo.size.width * CGFloat(min(1, max(0, value))))
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2)
                    .offset(x: geo.size.width * CGFloat(settings.sensitivity))
            }
        }
        .frame(width: 96, height: 8)
    }
}

// MARK: - Рекорды и история

struct RecordsView: View {
    @ObservedObject var store: Store

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !store.records.isEmpty {
                        Text("Рекорды по трекам")
                            .font(.title3.bold())
                            .foregroundColor(.white)
                        ForEach(sortedRecords, id: \.trackId) { record in
                            HStack(spacing: 12) {
                                Text(record.bestRank)
                                    .font(.title.bold())
                                    .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                                    .frame(width: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(record.title)
                                        .font(.headline)
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text(record.artist)
                                        .font(.subheadline)
                                        .foregroundColor(.white.opacity(0.6))
                                        .lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("\(record.bestScore)")
                                        .font(.headline.monospacedDigit())
                                        .foregroundColor(.white)
                                    Text("\(Int(record.bestAccuracy))% · игр: \(record.plays)\(record.completed ? " · пройден" : "")")
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.55))
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
                        }
                    }
                    if !store.history.isEmpty {
                        Text("Последние игры")
                            .font(.title3.bold())
                            .foregroundColor(.white)
                        ForEach(store.history) { entry in
                            HStack(spacing: 12) {
                                Image(systemName: entry.completed ? "checkmark.circle.fill" : "skull.fill")
                                    .foregroundColor(entry.completed ? NoteKind.hold.color : Color(red: 1, green: 0.35, blue: 0.4))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.subheadline.bold())
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text("\(entry.artist) · \(entry.difficulty)")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.55))
                                        .lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("\(entry.score)")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundColor(.white)
                                    Text("ранг \(entry.rank) · \(Int(entry.accuracy))%")
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.55))
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
                        }
                    }
                }
                .padding(18)
            }
        }
        .navigationTitle("Рекорды")
        .toolbarBackground(Theme.background, for: .navigationBar)
    }

    private var sortedRecords: [TrackRecord] {
        store.records.values.sorted { $0.bestScore > $1.bestScore }
    }
}
