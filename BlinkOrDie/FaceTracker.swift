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
            let l = swapEyes ? rawRight : rawLeft
            let r = swapEyes ? rawLeft : rawRight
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

    private func eyeDidClose(_ side: EyeSide) {
        let now = Date()
        if let pending = pendingSide, let pendingAt = pendingDate,
           pending != side, now.timeIntervalSince(pendingAt) < 0.14 {
            // Второй глаз закрылся почти сразу — это либо «оба»,
            // либо подмигивание с частичным прикрытием второго глаза.
            pendingWork?.cancel()
            pendingSide = nil
            pendingDate = nil
            let resolved = resolveBoth()
            emit(side: resolved, date: pendingAt)
            return
        }
        // Ждём 140 мс: вдруг второй глаз тоже закроется.
        pendingSide = side
        pendingDate = now
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let s = self.pendingSide, let d = self.pendingDate else { return }
            self.pendingSide = nil
            self.pendingDate = nil
            // Если к этому моменту закрыты оба, но второй закрылся поздно —
            // всё равно классифицируем по доминированию.
            if self.leftClosed && self.rightClosed {
                self.emit(side: self.resolveBoth(), date: d)
            } else {
                self.emit(side: s, date: d)
            }
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    /// Оба глаза закрыты: если один закрыт заметно сильнее — это подмигивание им.
    private func resolveBoth() -> EyeSide {
        let diff = leftValue - rightValue
        if diff > 0.30 { return .left }
        if diff < -0.30 { return .right }
        return .both
    }

    private func emit(side: EyeSide, date: Date) {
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
