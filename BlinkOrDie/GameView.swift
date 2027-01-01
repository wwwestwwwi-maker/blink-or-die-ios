import SwiftUI

struct GameView: View {
    var track: GameTrack
    var difficulty: Difficulty
    var livesMode: LivesMode
    var tapMode: Bool
    @ObservedObject var settings: Settings
    @ObservedObject var store: Store
    @ObservedObject var tracker: FaceTracker
    var onClose: () -> Void

    @StateObject private var engine = GameEngine()
    @State private var showJudgment = false
    @State private var missFlash = false
    @State private var showOpenEyes = false
    @State private var started = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.03, blue: 0.22),
                                    Theme.background,
                                    Color(red: 0.02, green: 0.0, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            // Воксельное 3D с пиксельным рендером (Scene3D.swift).
            // Тряска при промахе — камерой внутри сцены.
            Scene3DView(engine: engine, difficulty: difficulty,
                        leftClosed: engine.leftClosedEffective,
                        rightClosed: engine.rightClosedEffective)
                .ignoresSafeArea()

            if missFlash {
                Color.red.opacity(0.22)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if tapMode && engine.phase == .playing {
                tapOverlay
            }

            hud
            eyeIndicators
            holdOverlay

            judgmentOverlay
            phaseOverlay
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            if !started {
                started = true
                engine.configure(settings: settings, store: store, tracker: tracker)
                engine.prepare(track: track, difficulty: difficulty,
                               livesMode: livesMode, tapMode: tapMode)
            }
        }
        .onDisappear {
            engine.stop()
        }
        .onChange(of: engine.hitSeq) { _, _ in
            flashJudgment()
        }
        .onChange(of: engine.holdReleaseSeq) { _, _ in
            // «Дзинь» прозвучал в движке — показываем «ОТКРЫВАЙ!».
            withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) {
                showOpenEyes = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                withAnimation(.easeOut(duration: 0.25)) {
                    showOpenEyes = false
                }
            }
        }
        .onChange(of: engine.missSeq) { _, _ in
            flashJudgment()
            missFlash = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                missFlash = false
            }
        }
    }

    // MARK: - HUD

    private var hud: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(engine.score)")
                        .font(.system(size: 30, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundColor(.white)
                        .shadow(color: Theme.accent, radius: 8)
                    Text("точность \(Int(engine.accuracy))%")
                        .font(.caption.bold())
                        .foregroundColor(.white.opacity(0.75))
                    if livesMode == .hearts {
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { i in
                                Image(systemName: i < engine.hearts ? "heart.fill" : "heart")
                                    .foregroundColor(Color(red: 1, green: 0.3, blue: 0.45))
                                    .font(.caption)
                            }
                        }
                    } else {
                        Label("1 промах = смерть", systemImage: "skull.fill")
                            .font(.caption2.bold())
                            .foregroundColor(Color(red: 1, green: 0.4, blue: 0.45))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 10) {
                        if engine.phase == .playing {
                            Button {
                                engine.pauseManually()
                            } label: {
                                Image(systemName: "pause.circle.fill")
                                    .font(.title)
                                    .foregroundColor(.white.opacity(0.85))
                            }
                        }
                        Button {
                            onClose()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title)
                                .foregroundColor(.white.opacity(0.6))
                        }
                    }
                    if settings.showCameraPreview && !tapMode && FaceTracker.isSupported {
                        FacePreviewView(tracker: tracker)
                            .frame(width: 78, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .stroke(tracker.facePresent ? NoteKind.hold.color : Color.red,
                                        lineWidth: 2))
                    }
                }
            }
            // Прогресс трека
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.15))
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * CGFloat(engine.progress))
                }
            }
            .frame(height: 5)
            HStack {
                Text("\(track.artist) — \(track.title)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                Spacer()
                Text("\(formatTime(engine.currentTime)) / \(formatTime(engine.duration))")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.55))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var eyeIndicators: some View {
        VStack {
            Spacer()
            HStack {
                VStack(spacing: 2) {
                    EyeView(color: Theme.leftEye,
                            closedAmount: tapMode ? (engine.tapLeftClosed ? 1 : 0) : tracker.leftValue,
                            size: 62)
                    Text("ЛЕВЫЙ")
                        .font(.caption2.bold())
                        .foregroundColor(Theme.leftEye)
                }
                Spacer()
                if engine.combo >= 2 && engine.phase == .playing {
                    VStack(spacing: 0) {
                        Text("\(engine.combo)")
                            .font(.system(size: 34, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundColor(.white)
                            .shadow(color: Theme.accent, radius: 10)
                        Text("КОМБО")
                            .font(.caption2.bold())
                            .foregroundColor(Theme.accent)
                    }
                }
                Spacer()
                VStack(spacing: 2) {
                    EyeView(color: Theme.rightEye,
                            closedAmount: tapMode ? (engine.tapRightClosed ? 1 : 0) : tracker.rightValue,
                            size: 62)
                    Text("ПРАВЫЙ")
                        .font(.caption2.bold())
                        .foregroundColor(Theme.rightEye)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 14)
        }
        .allowsHitTesting(false)
    }

    private var tapOverlay: some View {
        HStack(spacing: 0) {
            tapZone(side: .left)
            tapZone(side: .right)
        }
        .ignoresSafeArea()
    }

    private func tapZone(side: EyeSide) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in engine.tapDown(side: side) }
                    .onEnded { _ in engine.tapUp(side: side) }
            )
    }

    private var judgmentOverlay: some View {
        VStack {
            Spacer().frame(height: 150)
            if showJudgment, let judgment = engine.lastJudgment {
                Text(judgment.rawValue)
                    .font(.system(size: 40, weight: .black, design: .rounded))
                    .foregroundColor(judgment.color)
                    .shadow(color: judgment.color, radius: 14)
                    .scaleEffect(showJudgment ? 1 : 0.6)
                    .transition(.scale.combined(with: .opacity))
            }
            Spacer()
        }
        .allowsHitTesting(false)
    }

    private func flashJudgment() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) {
            showJudgment = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            withAnimation(.easeOut(duration: 0.2)) {
                showJudgment = false
            }
        }
    }

    // MARK: - Оверлеи фаз

    @ViewBuilder
    private var phaseOverlay: some View {
        switch engine.phase {
        case .loading:
            dimOverlay {
                VStack(spacing: 16) {
                    ProgressView()
                        .tint(Theme.accent)
                        .scaleEffect(1.5)
                    Text(engine.loadingMessage)
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("\(track.artist) — \(track.title)")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.65))
                }
            }
        case .countdown, .resumeCountdown:
            dimOverlay {
                VStack(spacing: 14) {
                    if !tapMode && FaceTracker.isSupported && !tracker.facePresent {
                        Image(systemName: "faceid")
                            .font(.system(size: 54))
                            .foregroundColor(Theme.leftEye)
                        Text("Покажи лицо камере")
                            .font(.title3.bold())
                            .foregroundColor(.white)
                        Text("Держи телефон перед собой, чтобы оба глаза были в кадре.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    } else {
                        Text("\(max(1, engine.countdownValue))")
                            .font(.system(size: 110, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .shadow(color: Theme.rightEye, radius: 24)
                        Text(engine.phase == .countdown ? "Приготовься моргать" : "Продолжаем")
                            .font(.headline)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 30)
            }
        case .paused:
            dimOverlay {
                VStack(spacing: 18) {
                    if engine.pauseReason == .faceLost {
                        Image(systemName: "faceid")
                            .font(.system(size: 54))
                            .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                        Text("Лицо потеряно")
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        Text("Верни лицо в кадр — игра продолжится сама после отсчёта 3-2-1.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                    } else {
                        Text("Пауза")
                            .font(.title.bold())
                            .foregroundColor(.white)
                        NeonButton(title: "Продолжить", systemImage: "play.fill") {
                            engine.resume()
                        }
                    }
                    NeonButton(title: "Заново", systemImage: "arrow.counterclockwise",
                               color: Theme.accent) {
                        engine.restart()
                    }
                    Button("Выйти") { onClose() }
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding(.horizontal, 40)
            }
        case .finished, .dead:
            resultOverlay
        case .failed:
            dimOverlay {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                    Text(engine.errorMessage)
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                    NeonButton(title: "Назад", systemImage: "chevron.left") {
                        onClose()
                    }
                }
                .padding(.horizontal, 40)
            }
        case .idle, .playing:
            EmptyView()
        }
    }

    private func dimOverlay<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.62).ignoresSafeArea()
            content()
        }
    }

    private var resultOverlay: some View {
        let dead = engine.phase == .dead
        return dimOverlay {
            ScrollView {
                VStack(spacing: 16) {
                    Text(dead ? "ПРОИГРЫШ" : "ТРЕК ПРОЙДЕН")
                        .font(.system(size: 38, weight: .black, design: .rounded))
                        .foregroundColor(dead ? Color(red: 1, green: 0.3, blue: 0.35) : NoteKind.hold.color)
                        .shadow(color: dead ? Color.red : NoteKind.hold.color, radius: 16)
                    if dead {
                        Text("Ты умер на ноте \(engine.deathNoteNumber) из \(engine.notes.count) — \(Int(engine.deathPercent))% трека.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                    Text(engine.rank)
                        .font(.system(size: 84, weight: .black, design: .rounded))
                        .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                        .shadow(color: Color(red: 1, green: 0.85, blue: 0.25), radius: 20)
                    if engine.isNewRecord {
                        Label("Новый рекорд!", systemImage: "trophy.fill")
                            .font(.headline)
                            .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                    }
                    VStack(spacing: 6) {
                        resultRow("Счёт", "\(engine.score)")
                        resultRow("Точность", "\(Int(engine.accuracy))%")
                        resultRow("Макс. комбо", "\(engine.maxCombo)")
                        resultRow("PERFECT", "\(engine.perfectCount)")
                        resultRow("GREAT", "\(engine.greatCount)")
                        resultRow("GOOD", "\(engine.goodCount)")
                        resultRow("MISS", "\(engine.missCount)")
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Theme.panel))
                    NeonButton(title: dead ? "Ещё раз. Не умри." : "Играть снова",
                               systemImage: "arrow.counterclockwise",
                               color: Theme.rightEye) {
                        engine.restart()
                    }
                    Button("К трекам") { onClose() }
                        .foregroundColor(.white.opacity(0.75))
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 30)
            }
        }
    }

    private func resultRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundColor(.white.opacity(0.7))
            Spacer()
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundColor(.white)
        }
    }

    // MARK: - Hold: прогресс, остаток времени и «ОТКРЫВАЙ!»

    private var holdOverlay: some View {
        VStack {
            Spacer()
            if engine.holdingNoteId != nil && engine.phase == .playing {
                VStack(spacing: 8) {
                    Text("ДЕРЖИ ЗАЖМУРИВШИСЬ")
                        .font(.headline.bold())
                        .foregroundColor(NoteKind.hold.color)
                        .shadow(color: NoteKind.hold.color, radius: 10)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18))
                            Capsule().fill(NoteKind.hold.color)
                                .frame(width: geo.size.width * CGFloat(engine.holdProgress))
                        }
                    }
                    .frame(width: 230, height: 10)
                    Text(String(format: "ещё %.1f с — жди «дзинь»", engine.holdRemaining))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 18)
                    .fill(Color.black.opacity(0.45)))
                .padding(.bottom, 108)
            }
            if showOpenEyes {
                Text("ОТКРЫВАЙ! 🔔")
                    .font(.system(size: 42, weight: .black, design: .rounded))
                    .foregroundColor(NoteKind.hold.color)
                    .shadow(color: NoteKind.hold.color, radius: 18)
                    .scaleEffect(showOpenEyes ? 1 : 0.6)
                    .transition(.scale.combined(with: .opacity))
                    .padding(.bottom, 150)
            }
        }
        .allowsHitTesting(false)
    }
}
