import SwiftUI

private struct Particle {
    let id: UUID
    let startX: Double // нормализованные координаты 0...1
    let startY: Double
    let vx: Double
    let vy: Double
    let birth: Date
    let color: Color
    let radius: Double
}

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
    @State private var particles: [Particle] = []
    @State private var showJudgment = false
    @State private var missFlash = false
    @State private var started = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.03, blue: 0.22),
                                    Theme.background,
                                    Color(red: 0.02, green: 0.0, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            GeometryReader { geo in
                Canvas { context, size in
                    drawTrack(context: context, size: size)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()
            .offset(x: missFlash ? 6 : 0)
            .animation(.easeInOut(duration: 0.05).repeatCount(5, autoreverses: true), value: missFlash)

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
            spawnParticles(kind: engine.lastHitKind ?? .both)
            flashJudgment()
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

    private func spawnParticles(kind: NoteKind) {
        let startX: Double
        switch kind {
        case .left: startX = 0.30
        case .right: startX = 0.70
        case .both, .hold: startX = 0.50
        }
        let now = Date()
        particles = particles.filter { now.timeIntervalSince($0.birth) < 0.7 }
        for _ in 0..<16 {
            let angle = Double.random(in: 0...(2 * Double.pi))
            let speed = Double.random(in: 0.10...0.38)
            particles.append(Particle(
                id: UUID(), startX: startX, startY: 0.82,
                vx: cos(angle) * speed, vy: sin(angle) * speed - 0.18,
                birth: now, color: kind.color,
                radius: Double.random(in: 2.5...5.5)))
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

    // MARK: - Отрисовка трассы

    private func drawTrack(context: GraphicsContext, size: CGSize) {
        let w = size.width
        let h = size.height
        let horizonY = h * 0.14
        let hitY = h * 0.82
        let now = engine.currentTime
        let approach = difficulty.approachTime

        func factor(_ p: Double) -> Double { pow(max(0, p), 1.7) }
        func yFor(_ p: Double) -> CGFloat {
            horizonY + (hitY - horizonY) * CGFloat(factor(p))
        }
        func laneX(left: Bool, p: Double) -> CGFloat {
            let top: CGFloat = left ? w * 0.445 : w * 0.555
            let bottom: CGFloat = left ? w * 0.30 : w * 0.70
            return top + (bottom - top) * CGFloat(factor(p))
        }

        // Трасса
        var trackPath = Path()
        trackPath.move(to: CGPoint(x: w * 0.36, y: horizonY))
        trackPath.addLine(to: CGPoint(x: w * 0.64, y: horizonY))
        trackPath.addLine(to: CGPoint(x: w * 0.94, y: h * 0.98))
        trackPath.addLine(to: CGPoint(x: w * 0.06, y: h * 0.98))
        trackPath.closeSubpath()
        context.fill(trackPath, with: .color(Color(red: 0.09, green: 0.05, blue: 0.20).opacity(0.85)))
        context.stroke(trackPath, with: .color(Theme.accent.opacity(0.55)), lineWidth: 2)

        // Подсветка дорожек при закрытых глазах
        if engine.leftClosedEffective {
            var lane = Path()
            lane.move(to: CGPoint(x: w * 0.36, y: horizonY))
            lane.addLine(to: CGPoint(x: w * 0.50, y: horizonY))
            lane.addLine(to: CGPoint(x: w * 0.50, y: h * 0.98))
            lane.addLine(to: CGPoint(x: w * 0.06, y: h * 0.98))
            lane.closeSubpath()
            context.fill(lane, with: .color(Theme.leftEye.opacity(0.16)))
        }
        if engine.rightClosedEffective {
            var lane = Path()
            lane.move(to: CGPoint(x: w * 0.50, y: horizonY))
            lane.addLine(to: CGPoint(x: w * 0.64, y: horizonY))
            lane.addLine(to: CGPoint(x: w * 0.94, y: h * 0.98))
            lane.addLine(to: CGPoint(x: w * 0.50, y: h * 0.98))
            lane.closeSubpath()
            context.fill(lane, with: .color(Theme.rightEye.opacity(0.16)))
        }

        // Центральная линия
        var center = Path()
        center.move(to: CGPoint(x: w * 0.50, y: horizonY))
        center.addLine(to: CGPoint(x: w * 0.50, y: h * 0.98))
        context.stroke(center, with: .color(Color.white.opacity(0.18)), lineWidth: 1.5)

        // Движущиеся поперечные линии (пульс трассы)
        if engine.phase == .playing || engine.phase == .paused {
            var beatTime = (now * 2).rounded(.down) / 2
            while beatTime < now + approach {
                let p = 1 - (beatTime - now) / approach
                if p > 0 && p <= 1 {
                    let y = yFor(p)
                    let leftX = w * 0.36 + (w * 0.06 - w * 0.36) * CGFloat(factor(p))
                    let rightX = w * 0.64 + (w * 0.94 - w * 0.64) * CGFloat(factor(p))
                    var line = Path()
                    line.move(to: CGPoint(x: leftX, y: y))
                    line.addLine(to: CGPoint(x: rightX, y: y))
                    context.stroke(line, with: .color(Theme.accent.opacity(0.16)), lineWidth: 1.5)
                }
                beatTime += 0.5
            }
        }

        // Линия попадания
        var hitLine = Path()
        hitLine.move(to: CGPoint(x: w * 0.10, y: hitY))
        hitLine.addLine(to: CGPoint(x: w * 0.90, y: hitY))
        context.stroke(hitLine, with: .color(Color.white.opacity(0.85)), lineWidth: 3)

        // Рецепторы
        drawReceptor(context: context, center: CGPoint(x: laneX(left: true, p: 1), y: hitY),
                     color: Theme.leftEye, active: engine.leftClosedEffective)
        drawReceptor(context: context, center: CGPoint(x: laneX(left: false, p: 1), y: hitY),
                     color: Theme.rightEye, active: engine.rightClosedEffective)

        // Ноты (сначала дальние)
        let visible = engine.notes.filter { note in
            let pEnd = 1 - ((note.time + note.holdDuration) - now) / approach
            let pStart = 1 - (note.time - now) / approach
            return pEnd > -0.05 && pStart < 1.25
        }
        for note in visible {
            drawNote(context: context, note: note, now: now, approach: approach,
                     size: size, yFor: yFor, laneX: laneX)
        }

        // Частицы
        let nowDate = Date()
        for particle in particles {
            let age = nowDate.timeIntervalSince(particle.birth)
            if age > 0.65 { continue }
            let x = (particle.startX + particle.vx * age) * Double(w)
            let y = (particle.startY + particle.vy * age + 0.55 * age * age) * Double(h)
            let alpha = max(0, 1 - age / 0.65)
            let r = particle.radius
            let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(particle.color.opacity(alpha)))
        }
    }

    private func drawReceptor(context: GraphicsContext, center: CGPoint, color: Color, active: Bool) {
        let radius: CGFloat = active ? 34 : 30
        let rect = CGRect(x: center.x - radius, y: center.y - radius,
                          width: radius * 2, height: radius * 2)
        if active {
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.45)))
        }
        context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 3.5)
        let inner = CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
        context.fill(Path(ellipseIn: inner), with: .color(color))
    }

    private func drawNote(context: GraphicsContext, note: ChartNote, now: Double,
                          approach: Double, size: CGSize,
                          yFor: (Double) -> CGFloat,
                          laneX: (Bool, Double) -> CGFloat) {
        let w = size.width
        let p = 1 - (note.time - now) / approach
        let judgment = engine.judged[note.id]
        if let judgment = judgment, judgment != .miss {
            return // попавшая нота исчезает (частицы вместо неё)
        }
        let isMissed = judgment == .miss
        let color = isMissed ? Color.gray : note.kind.color
        let alpha: Double = isMissed ? 0.45 : 1

        if note.kind == .hold {
            let pEnd = 1 - ((note.time + note.holdDuration) - now) / approach
            let holding = engine.holdingNoteId == note.id
            let startP = holding ? 1.0 : p
            let yStart = yFor(min(startP, 1.2))
            let yEnd = yFor(max(pEnd, 0))
            let widthAtStart = w * (0.10 + 0.30 * CGFloat(pow(max(0, min(startP, 1)), 1.7)))
            let widthAtEnd = w * (0.10 + 0.30 * CGFloat(pow(max(0, min(pEnd, 1)), 1.7)))
            var bar = Path()
            bar.move(to: CGPoint(x: w * 0.5 - widthAtEnd / 2, y: yEnd))
            bar.addLine(to: CGPoint(x: w * 0.5 + widthAtEnd / 2, y: yEnd))
            bar.addLine(to: CGPoint(x: w * 0.5 + widthAtStart / 2, y: yStart))
            bar.addLine(to: CGPoint(x: w * 0.5 - widthAtStart / 2, y: yStart))
            bar.closeSubpath()
            context.fill(bar, with: .color(color.opacity((holding ? 0.75 : 0.45) * alpha)))
            context.stroke(bar, with: .color(color.opacity(alpha)), lineWidth: 2.5)
            // Голова hold-ноты
            if !holding && p <= 1.2 {
                drawWideNote(context: context, centerX: w * 0.5, y: yFor(p),
                             width: widthAtStart, color: color, alpha: alpha)
            }
            if holding {
                // Кольцо удержания на линии попадания
                let ringRect = CGRect(x: w * 0.5 - 40, y: yFor(1) - 40, width: 80, height: 80)
                context.stroke(Path(ellipseIn: ringRect),
                               with: .color(NoteKind.hold.color), lineWidth: 5)
            }
            return
        }

        if p < 0 || p > 1.25 { return }
        let y = yFor(p)
        let scale = 0.28 + 0.72 * pow(max(0, min(p, 1)), 1.4)
        switch note.kind {
        case .left, .right:
            let x = laneX(note.kind == .left, p)
            let radius = 30 * CGFloat(scale)
            let rect = CGRect(x: x - radius, y: y - radius * 0.82,
                              width: radius * 2, height: radius * 1.64)
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
            context.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.85 * alpha)),
                           lineWidth: 2.5)
            let pupil = CGRect(x: x - radius * 0.32, y: y - radius * 0.32,
                               width: radius * 0.64, height: radius * 0.64)
            context.fill(Path(ellipseIn: pupil), with: .color(Color.black.opacity(0.75 * alpha)))
        case .both:
            let width = w * CGFloat(0.16 + 0.46 * pow(max(0, min(p, 1)), 1.7))
            drawWideNote(context: context, centerX: w * 0.5, y: y,
                         width: width, color: color, alpha: alpha)
        case .hold:
            break
        }
    }

    private func drawWideNote(context: GraphicsContext, centerX: CGFloat, y: CGFloat,
                              width: CGFloat, color: Color, alpha: Double) {
        let height = max(12, width * 0.16)
        let rect = CGRect(x: centerX - width / 2, y: y - height / 2,
                          width: width, height: height)
        let path = Path(roundedRect: rect, cornerRadius: height / 2)
        context.fill(path, with: .color(color.opacity(alpha)))
        context.stroke(path, with: .color(Color.white.opacity(0.85 * alpha)), lineWidth: 2.5)
    }
}
