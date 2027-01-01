import SwiftUI
import ARKit
import SceneKit

struct BlinkEvent: Equatable {
    let id: UUID
    let side: EyeSide
    let date: Date
}

/// Реальное считывание морганий через ARKit Face Tracking (TrueDepth).
/// Blend shapes eyeBlinkLeft / eyeBlinkRight, порог с гистерезисом,
/// классификация «левый / правый / оба» с учётом доминирования одного глаза
/// (подмигивание одним глазом часто частично прикрывает второй).
///
/// ВАЖНО про стороны (проверено на телефоне Тимы в v1): ARKit отдаёт
/// eyeBlinkLeft для глаза, который на фронтальной камере выглядит левым
/// для смотрящего, то есть анатомически это ПРАВЫЙ глаз игрока. Поэтому
/// по умолчанию маппинг инвертирован: анатомически левый глаз игрока =
/// eyeBlinkRight. Тумблер swapEyes возвращает прямое соответствие,
/// если на каком-то устройстве окажется наоборот.
final class FaceTracker: NSObject, ObservableObject, ARSessionDelegate {

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    let session = ARSession()

    @Published var facePresent: Bool = false
    @Published var leftValue: Double = 0     // 0 = открыт, 1 = закрыт (уже с учётом swap)
    @Published var rightValue: Double = 0
    @Published var leftClosed: Bool = false
    @Published var rightClosed: Bool = false
    @Published var lastEvent: BlinkEvent? = nil
    @Published var sessionError: String? = nil
    @Published var isRunning: Bool = false

    /// Порог закрытия (0.30...0.80). Открытие — на 0.22 ниже (гистерезис).
    var closeThreshold: Double = 0.52
    var swapEyes: Bool = false

    /// Вызывается на главном потоке при каждом распознанном моргании.
    var onBlink: ((BlinkEvent) -> Void)? = nil

    private var lastEmittedSide: EyeSide? = nil
    private var lastEmittedDate: Date = Date.distantPast
    private var pendingSide: EyeSide? = nil
    private var pendingDate: Date? = nil
    private var pendingWork: DispatchWorkItem? = nil
    private var lastFaceSeen: Date = Date.distantPast
    private var watchdog: Timer? = nil

    override init() {
        super.init()
        session.delegate = self
        session.delegateQueue = DispatchQueue.main
    }

    func apply(settings: Settings) {
        closeThreshold = settings.sensitivity
        swapEyes = settings.swapEyes
    }

    func start() {
        guard FaceTracker.isSupported else {
            sessionError = "На этом устройстве нет Face Tracking (нужна фронтальная камера TrueDepth)."
            return
        }
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = false
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
        lastFaceSeen = Date()
        startWatchdog()
    }

    func stop() {
        session.pause()
        isRunning = false
        facePresent = false
        leftClosed = false
        rightClosed = false
        leftValue = 0
        rightValue = 0
        pendingWork?.cancel()
        pendingSide = nil
        pendingDate = nil
        watchdog?.invalidate()
        watchdog = nil
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self, self.isRunning else { return }
            if self.facePresent && Date().timeIntervalSince(self.lastFaceSeen) > 0.8 {
                self.facePresent = false
                self.leftClosed = false
                self.rightClosed = false
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    // MARK: - ARSessionDelegate (главный поток)

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        for anchor in anchors {
            guard let face = anchor as? ARFaceAnchor else { continue }
            if !face.isTracked {
                if facePresent { facePresent = false }
                continue
            }
            lastFaceSeen = Date()
            if !facePresent { facePresent = true }

            let rawLeft = face.blendShapes[.eyeBlinkLeft]?.doubleValue ?? 0
            let rawRight = face.blendShapes[.eyeBlinkRight]?.doubleValue ?? 0
            // v2: исправленная инверсия — левый глаз игрока это eyeBlinkRight.
            let l = swapEyes ? rawLeft : rawRight
            let r = swapEyes ? rawRight : rawLeft
            leftValue = l
            rightValue = r
            updateEye(isLeft: true, value: l)
            updateEye(isLeft: false, value: r)
        }
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for anchor in anchors where anchor is ARFaceAnchor {
            facePresent = false
            leftClosed = false
            rightClosed = false
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        sessionError = error.localizedDescription
        facePresent = false
    }

    func sessionWasInterrupted(_ session: ARSession) {
        facePresent = false
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        if isRunning {
            let config = ARFaceTrackingConfiguration()
            config.isLightEstimationEnabled = false
            session.run(config, options: [.resetTracking, .removeExistingAnchors])
        }
    }

    // MARK: - Детект морганий

    private func updateEye(isLeft: Bool, value: Double) {
        let openThreshold = max(0.08, closeThreshold - 0.22)
        if isLeft {
            if !leftClosed && value >= closeThreshold {
                leftClosed = true
                eyeDidClose(.left)
            } else if leftClosed && value <= openThreshold {
                leftClosed = false
            }
        } else {
            if !rightClosed && value >= closeThreshold {
                rightClosed = true
                eyeDidClose(.right)
            } else if rightClosed && value <= openThreshold {
                rightClosed = false
            }
        }
    }

    /// Окно ожидания второго глаза. v1 ждала 140 мс — ощутимая задержка.
    /// v2: полное окно 75 мс, а если через 35 мс второй глаз явно открыт
    /// и закрывшийся доминирует — решаем сразу, не дожидаясь конца окна.
    /// Дата события всегда = момент ПЕРВОГО закрытия, судейство откатывает
    /// время на всю задержку классификации.
    private static let classifyWindow: Double = 0.075
    private static let earlyCheckDelay: Double = 0.035

    private func eyeDidClose(_ side: EyeSide) {
        let now = Date()
        // Второй глаз закрылся сразу после уже выпущенного одиночного
        // события — это хвост того же моргания обоими, а не новая нота
        // (минимальный интервал нот в чарте 0.34 с, так что безопасно).
        if pendingSide == nil, let last = lastEmittedSide, last != .both,
           last != side, now.timeIntervalSince(lastEmittedDate) < 0.12 {
            return
        }
        if let pending = pendingSide, let pendingAt = pendingDate,
           pending != side, now.timeIntervalSince(pendingAt) < FaceTracker.classifyWindow {
            // Второй глаз закрылся почти сразу — это либо «оба»,
            // либо подмигивание с частичным прикрытием второго глаза.
            pendingWork?.cancel()
            pendingSide = nil
            pendingDate = nil
            let resolved = resolveBoth()
            emit(side: resolved, date: pendingAt)
            return
        }
        // Предыдущее событие так и не выпустилось (второй глаз закрылся
        // уже после окна) — выпускаем его сейчас, не теряем.
        if let pending = pendingSide, let pendingAt = pendingDate {
            pendingWork?.cancel()
            pendingSide = nil
            pendingDate = nil
            emit(side: pending, date: pendingAt)
        }
        // Ждём: вдруг второй глаз тоже закроется (это «оба»).
        pendingSide = side
        pendingDate = now
        scheduleClassification(after: FaceTracker.earlyCheckDelay, isEarlyCheck: true)
    }

    private func scheduleClassification(after delay: Double, isEarlyCheck: Bool) {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let side = self.pendingSide,
                  let date = self.pendingDate else { return }
            if self.leftClosed && self.rightClosed {
                self.pendingSide = nil
                self.pendingDate = nil
                self.emit(side: self.resolveBoth(), date: date)
                return
            }
            if isEarlyCheck {
                // Раннее решение: один глаз закрыт сильно, второй явно
                // открыт — это подмигивание, ждать дальше незачем.
                let closedValue = side == .left ? self.leftValue : self.rightValue
                let otherValue = side == .left ? self.rightValue : self.leftValue
                let openThreshold = max(0.08, self.closeThreshold - 0.22)
                if closedValue - otherValue > 0.35 && otherValue < openThreshold {
                    self.pendingSide = nil
                    self.pendingDate = nil
                    self.emit(side: side, date: date)
                    return
                }
                // Неочевидно — дожидаемся конца полного окна.
                let remaining = FaceTracker.classifyWindow - FaceTracker.earlyCheckDelay
                self.scheduleClassification(after: remaining, isEarlyCheck: false)
                return
            }
            self.pendingSide = nil
            self.pendingDate = nil
            self.emit(side: side, date: date)
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Оба глаза закрыты: если один закрыт заметно сильнее — это подмигивание им.
    private func resolveBoth() -> EyeSide {
        let diff = leftValue - rightValue
        if diff > 0.30 { return .left }
        if diff < -0.30 { return .right }
        return .both
    }

    private func emit(side: EyeSide, date: Date) {
        lastEmittedSide = side
        lastEmittedDate = date
        let event = BlinkEvent(id: UUID(), side: side, date: date)
        lastEvent = event
        onBlink?(event)
    }

    var bothClosed: Bool { leftClosed && rightClosed }
}

// MARK: - Превью камеры (та же ARSession)

struct FacePreviewView: UIViewRepresentable {
    let tracker: FaceTracker

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = tracker.session
        view.automaticallyUpdatesLighting = false
        view.showsStatistics = false
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        if uiView.session !== tracker.session {
            uiView.session = tracker.session
        }
    }
}
