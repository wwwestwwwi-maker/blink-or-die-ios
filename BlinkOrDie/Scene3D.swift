import SwiftUI
import SceneKit
import UIKit

// MARK: - Воксельное 3D + пиксельная графика (v2)
//
// Настоящая SceneKit-сцена: трасса-шоссе вдаль, воксельные кубы-«глаза»
// вместо нот, столбы-кристаллы по бокам, звёзды-кубики, горы-пирамиды,
// луна-куб и туман на горизонте. Пиксельность — рендер в низком
// разрешении (contentScaleFactor 0.25) без антиалиасинга и с
// magnificationFilter = .nearest: картинка крупными пикселями, как
// ретро-3D. HUD/оверлеи/индикаторы глаз остаются SwiftUI поверх.
//
// Позиции нот считаются от engine.currentTime: z = -(note.time - now) * speed,
// где speed = visibleDistance / approachTime. Обновление — CADisplayLink
// на главном потоке, ноды нот пересоздаются при смене чарта.

private func uiColor(for kind: NoteKind) -> UIColor {
    switch kind {
    case .left: return UIColor(red: 0.20, green: 0.75, blue: 1.00, alpha: 1)
    case .right: return UIColor(red: 1.00, green: 0.30, blue: 0.65, alpha: 1)
    case .both: return UIColor(red: 1.00, green: 0.85, blue: 0.20, alpha: 1)
    case .hold: return UIColor(red: 0.25, green: 1.00, blue: 0.55, alpha: 1)
    }
}

private func scaled(_ color: UIColor, _ factor: CGFloat) -> UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    return UIColor(red: min(1, r * factor), green: min(1, g * factor),
                   blue: min(1, b * factor), alpha: a)
}

/// Детерминированный генератор для звёзд/декора (без SystemRandom).
private struct LCG {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 33) % 100000) / 100000.0
    }
    mutating func range(_ lo: Double, _ hi: Double) -> Double {
        lo + next() * (hi - lo)
    }
}

struct Scene3DView: UIViewRepresentable {
    @ObservedObject var engine: GameEngine
    var difficulty: Difficulty
    var leftClosed: Bool
    var rightClosed: Bool

    func makeCoordinator() -> Scene3DCoordinator {
        Scene3DCoordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = context.coordinator.scene
        view.backgroundColor = UIColor(red: 0.05, green: 0.02, blue: 0.13, alpha: 1)
        // Пиксельная графика: низкий рендер + nearest-увеличение.
        view.contentScaleFactor = 0.25
        view.antialiasingMode = .none
        view.layer.magnificationFilter = .nearest
        view.layer.minificationFilter = .nearest
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        context.coordinator.start(engine: engine, difficulty: difficulty)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        let coordinator = context.coordinator
        coordinator.engine = engine
        coordinator.difficulty = difficulty
        coordinator.leftClosed = leftClosed
        coordinator.rightClosed = rightClosed
        coordinator.noteMissSeq(engine.missSeq)
    }

    static func dismantleUIView(_ uiView: SCNView, coordinator: Scene3DCoordinator) {
        coordinator.stop()
    }
}

final class Scene3DCoordinator: NSObject {
    let scene = SCNScene()

    weak var engine: GameEngine? = nil
    var difficulty: Difficulty = .normal
    var leftClosed: Bool = false
    var rightClosed: Bool = false

    /// Видимая глубина трассы в единицах сцены.
    private let visibleDistance: Double = 42
    private let laneX: Double = 1.55
    private let noteY: Double = 0.85

    private let cameraNode = SCNNode()
    private let camera = SCNCamera()
    private let notesRoot = SCNNode()

    private var noteNodes: [Int: SCNNode] = [:]
    private var holdFillNodes: [Int: SCNNode] = [:]
    private var holdBeamMaterials: [Int: SCNMaterial] = [:]
    private var holdEndCaps: [Int: SCNNode] = [:]
    private var chartSignature: String = ""
    private var exploded: Set<Int> = []
    private var prevJudgedCount: Int = 0

    private var receptorNodes: [String: SCNNode] = [:]
    private var receptorMaterials: [String: SCNMaterial] = [:]
    private var leftLaneMaterial: SCNMaterial? = nil
    private var rightLaneMaterial: SCNMaterial? = nil
    private var movingTiles: [SCNNode] = []
    private var pillars: [(node: SCNNode, index: Int, offset: Double)] = []

    private struct Particle3D {
        let node: SCNNode
        var velocity: SCNVector3
        let birth: Date
    }
    private var particles: [Particle3D] = []
    private var rng = LCG(state: 0xB11C0D1E)

    private var displayLink: CADisplayLink? = nil
    private var shakeStart: Date? = nil
    private var lastMissSeq: Int = 0
    private var currentFov: Double = 62

    override init() {
        super.init()
        buildScene()
    }

    func start(engine: GameEngine, difficulty: Difficulty) {
        self.engine = engine
        self.difficulty = difficulty
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frameTick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    func noteMissSeq(_ seq: Int) {
        if seq != lastMissSeq {
            lastMissSeq = seq
            shakeStart = Date()
        }
    }

    // MARK: - Материалы и примитивы

    private func material(color: UIColor, emissionFactor: CGFloat = 0.55) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .lambert
        mat.diffuse.contents = scaled(color, 0.75)
        mat.emission.contents = scaled(color, emissionFactor)
        mat.shininess = 0
        return mat
    }

    private func box(width: Double, height: Double, length: Double,
                     color: UIColor, emissionFactor: CGFloat = 0.55) -> SCNNode {
        let geometry = SCNBox(width: CGFloat(width), height: CGFloat(height),
                              length: CGFloat(length), chamferRadius: 0)
        geometry.materials = [material(color: color, emissionFactor: emissionFactor)]
        return SCNNode(geometry: geometry)
    }

    // MARK: - Построение мира

    private func buildScene() {
        let sky = UIColor(red: 0.05, green: 0.02, blue: 0.13, alpha: 1)
        scene.background.contents = sky
        scene.fogColor = sky
        scene.fogStartDistance = 16
        scene.fogEndDistance = 52
        scene.fogDensityExponent = 1.0

        // Камера
        camera.fieldOfView = 62
        camera.zNear = 0.1
        camera.zFar = 180
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 5.2, 7.6)
        cameraNode.look(at: SCNVector3(0, 0.7, -12))
        scene.rootNode.addChildNode(cameraNode)

        // Свет
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = UIColor(red: 0.75, green: 0.70, blue: 0.95, alpha: 1)
        ambient.light?.intensity = 650
        scene.rootNode.addChildNode(ambient)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.color = UIColor.white
        sun.light?.intensity = 850
        sun.position = SCNVector3(5, 12, 6)
        sun.look(at: SCNVector3(0, 0, -14))
        scene.rootNode.addChildNode(sun)

        buildGroundAndTrack()
        buildReceptors()
        buildDecor()
        scene.rootNode.addChildNode(notesRoot)
    }

    private func buildGroundAndTrack() {
        // Земля за пределами трассы
        let ground = box(width: 90, height: 0.4, length: 120,
                         color: UIColor(red: 0.07, green: 0.04, blue: 0.16, alpha: 1),
                         emissionFactor: 0.06)
        ground.position = SCNVector3(0, -0.42, -45)
        scene.rootNode.addChildNode(ground)

        // Полотно трассы
        let track = box(width: 7.6, height: 0.22, length: 100,
                        color: UIColor(red: 0.10, green: 0.06, blue: 0.24, alpha: 1),
                        emissionFactor: 0.10)
        track.position = SCNVector3(0, -0.11, -42)
        scene.rootNode.addChildNode(track)

        // Дорожки: левая голубая, правая розовая (подсветка при закрытом глазе)
        let leftLane = box(width: 2.9, height: 0.06, length: 100,
                           color: scaled(uiColor(for: .left), 0.35),
                           emissionFactor: 0.25)
        leftLane.position = SCNVector3(Float(-laneX), 0.03, -42)
        leftLaneMaterial = leftLane.geometry?.materials.first
        scene.rootNode.addChildNode(leftLane)

        let rightLane = box(width: 2.9, height: 0.06, length: 100,
                            color: scaled(uiColor(for: .right), 0.35),
                            emissionFactor: 0.25)
        rightLane.position = SCNVector3(Float(laneX), 0.03, -42)
        rightLaneMaterial = rightLane.geometry?.materials.first
        scene.rootNode.addChildNode(rightLane)

        // Светящиеся бортики
        let leftRail = box(width: 0.20, height: 0.34, length: 100,
                           color: uiColor(for: .left), emissionFactor: 0.9)
        leftRail.position = SCNVector3(-3.85, 0.17, -42)
        scene.rootNode.addChildNode(leftRail)

        let rightRail = box(width: 0.20, height: 0.34, length: 100,
                            color: uiColor(for: .right), emissionFactor: 0.9)
        rightRail.position = SCNVector3(3.85, 0.17, -42)
        scene.rootNode.addChildNode(rightRail)

        // Центральный пунктир
        for i in 0..<26 {
            let dash = box(width: 0.16, height: 0.05, length: 1.4,
                           color: UIColor.white, emissionFactor: 0.35)
            dash.position = SCNVector3(0, 0.05, Float(4 - i * 3))
            scene.rootNode.addChildNode(dash)
        }

        // Бегущие поперечные плитки (движутся навстречу в такт скорости)
        for _ in 0..<24 {
            let tile = box(width: 7.6, height: 0.04, length: 0.22,
                           color: UIColor(red: 0.45, green: 0.30, blue: 0.95, alpha: 1),
                           emissionFactor: 0.5)
            tile.position = SCNVector3(0, 0.045, -20)
            movingTiles.append(tile)
            scene.rootNode.addChildNode(tile)
        }
    }

    private func makeReceptor(key: String, x: Double, color: UIColor, size: Double) {
        let root = SCNNode()
        root.position = SCNVector3(Float(x), Float(noteY), 0)
        let mat = material(color: color, emissionFactor: 0.9)
        let thickness = 0.16
        let half = size / 2
        let segments: [(Double, Double, Double, Double)] = [
            (0, half, size, thickness),    // верх
            (0, -half, size, thickness),   // низ
            (-half, 0, thickness, size),   // лево
            (half, 0, thickness, size)     // право
        ]
        for (sx, sy, w, h) in segments {
            let geometry = SCNBox(width: CGFloat(w), height: CGFloat(h),
                                  length: 0.22, chamferRadius: 0)
            geometry.materials = [mat]
            let segment = SCNNode(geometry: geometry)
            segment.position = SCNVector3(Float(sx), Float(sy), 0)
            root.addChildNode(segment)
        }
        let core = box(width: 0.30, height: 0.30, length: 0.30,
                       color: color, emissionFactor: 1.0)
        root.addChildNode(core)
        receptorNodes[key] = root
        receptorMaterials[key] = mat
        scene.rootNode.addChildNode(root)
    }

    private func buildReceptors() {
        makeReceptor(key: "left", x: -laneX, color: uiColor(for: .left), size: 1.75)
        makeReceptor(key: "right", x: laneX, color: uiColor(for: .right), size: 1.75)
        makeReceptor(key: "both", x: 0, color: uiColor(for: .both), size: 0.95)
        // Линия попадания поперёк трассы
        let line = box(width: 7.6, height: 0.07, length: 0.30,
                       color: UIColor.white, emissionFactor: 0.85)
        line.position = SCNVector3(0, 0.06, 0)
        scene.rootNode.addChildNode(line)
    }

    private func buildDecor() {
        var decorRng = LCG(state: 0xDEC0DE42)

        // Звёзды-кубики
        let starColors = [UIColor.white,
                          UIColor(red: 0.55, green: 0.85, blue: 1, alpha: 1),
                          UIColor(red: 1, green: 0.75, blue: 0.90, alpha: 1),
                          UIColor(red: 1, green: 0.92, blue: 0.60, alpha: 1)]
        for i in 0..<110 {
            let size = decorRng.range(0.10, 0.34)
            let star = box(width: size, height: size, length: size,
                           color: starColors[i % starColors.count],
                           emissionFactor: 1.0)
            star.position = SCNVector3(Float(decorRng.range(-26, 26)),
                                       Float(decorRng.range(4.5, 19)),
                                       Float(decorRng.range(-78, -18)))
            scene.rootNode.addChildNode(star)
        }

        // Луна-куб с кратерами
        let moonColor = UIColor(red: 1.0, green: 0.93, blue: 0.70, alpha: 1)
        let moon = box(width: 5.2, height: 5.2, length: 0.8,
                       color: moonColor, emissionFactor: 0.95)
        moon.position = SCNVector3(-11.5, 11.5, -72)
        scene.rootNode.addChildNode(moon)
        for (cx, cy, cs) in [(-12.8, 12.6, 1.0), (-10.2, 10.4, 0.8), (-11.0, 13.2, 0.6)] {
            let crater = box(width: cs, height: cs, length: 0.3,
                             color: scaled(moonColor, 0.72), emissionFactor: 0.7)
            crater.position = SCNVector3(Float(cx), Float(cy), -71.4)
            scene.rootNode.addChildNode(crater)
        }

        // Горы-пирамиды на горизонте (конус с 4 сегментами = пирамида)
        let mountainColor = UIColor(red: 0.16, green: 0.09, blue: 0.34, alpha: 1)
        let peaks: [(Double, Double, Double)] = [
            (-20, 9, -62), (-13, 12, -66), (-6, 7, -60), (7, 8, -61),
            (14, 13, -67), (21, 10, -63), (0, 6, -68)
        ]
        for (mx, mh, mz) in peaks {
            let cone = SCNCone(topRadius: 0, bottomRadius: CGFloat(mh * 0.85),
                               height: CGFloat(mh))
            cone.radialSegmentCount = 4
            cone.materials = [material(color: mountainColor, emissionFactor: 0.10)]
            let node = SCNNode(geometry: cone)
            node.position = SCNVector3(Float(mx), Float(mh / 2 - 0.3), Float(mz))
            node.eulerAngles = SCNVector3(0, Float.pi / 4, 0)
            // Снежная воксельная шапка
            let cap = box(width: 1.1, height: 0.7, length: 1.1,
                          color: UIColor.white, emissionFactor: 0.55)
            cap.position = SCNVector3(0, Float(mh / 2 - 0.55), 0)
            node.addChildNode(cap)
            scene.rootNode.addChildNode(node)
        }

        // Воксельные столбы-кристаллы по бокам (бегут навстречу)
        let pillarColors = [uiColor(for: .left), uiColor(for: .right),
                            UIColor(red: 0.65, green: 0.35, blue: 1, alpha: 1),
                            uiColor(for: .hold), uiColor(for: .both)]
        for side in [-1.0, 1.0] {
            for i in 0..<14 {
                let height = decorRng.range(1.6, 4.6)
                let color = pillarColors[(i + (side > 0 ? 2 : 0)) % pillarColors.count]
                let root = SCNNode()
                let trunk = box(width: 0.72, height: height, length: 0.72,
                                color: UIColor(red: 0.14, green: 0.09, blue: 0.30, alpha: 1),
                                emissionFactor: 0.12)
                trunk.position = SCNVector3(0, Float(height / 2), 0)
                root.addChildNode(trunk)
                let crystal = box(width: 1.05, height: 1.05, length: 1.05,
                                  color: color, emissionFactor: 0.95)
                crystal.position = SCNVector3(0, Float(height + 0.55), 0)
                crystal.eulerAngles = SCNVector3(Float.pi / 4, Float.pi / 4, 0)
                root.addChildNode(crystal)
                root.position = SCNVector3(Float(side * 5.6), 0, -20)
                pillars.append((node: root, index: i, offset: side > 0 ? 3 : 0))
                scene.rootNode.addChildNode(root)
            }
        }
    }

    // MARK: - Ноты

    private func eyeCube(color: UIColor, size: Double) -> SCNNode {
        let root = SCNNode()
        let body = box(width: size, height: size, length: size,
                       color: color, emissionFactor: 0.75)
        root.addChildNode(body)
        // Белок и зрачок спереди — куб-«глаз»
        let sclera = box(width: size * 0.58, height: size * 0.58, length: 0.14,
                         color: UIColor.white, emissionFactor: 0.85)
        sclera.position = SCNVector3(0, 0, Float(size / 2 + 0.05))
        root.addChildNode(sclera)
        let pupil = box(width: size * 0.30, height: size * 0.30, length: 0.16,
                        color: UIColor(red: 0.05, green: 0.03, blue: 0.10, alpha: 1),
                        emissionFactor: 0.05)
        pupil.position = SCNVector3(0, 0, Float(size / 2 + 0.10))
        root.addChildNode(pupil)
        return root
    }

    private func rebuildNotes(notes: [ChartNote], speed: Double) {
        for child in notesRoot.childNodes {
            child.removeFromParentNode()
        }
        noteNodes = [:]
        holdFillNodes = [:]
        holdBeamMaterials = [:]
        holdEndCaps = [:]
        exploded = []

        for note in notes {
            let color = uiColor(for: note.kind)
            let root = SCNNode()
            switch note.kind {
            case .left, .right:
                root.addChildNode(eyeCube(color: color, size: 1.18))
            case .both:
                let leftCube = eyeCube(color: color, size: 1.02)
                leftCube.position = SCNVector3(-0.88, 0, 0)
                root.addChildNode(leftCube)
                let rightCube = eyeCube(color: color, size: 1.02)
                rightCube.position = SCNVector3(0.88, 0, 0)
                root.addChildNode(rightCube)
                let bridge = box(width: 0.9, height: 0.34, length: 0.34,
                                 color: color, emissionFactor: 0.9)
                root.addChildNode(bridge)
            case .hold:
                let length = max(1.2, note.holdDuration * speed)
                // Балка-луч от головы до конца
                let beamGeometry = SCNBox(width: 1.65, height: 0.52,
                                          length: CGFloat(length), chamferRadius: 0)
                let beamMat = material(color: color, emissionFactor: 0.45)
                beamGeometry.materials = [beamMat]
                let beam = SCNNode(geometry: beamGeometry)
                beam.position = SCNVector3(0, 0, Float(-length / 2))
                root.addChildNode(beam)
                holdBeamMaterials[note.id] = beamMat
                // Налив прогресса удержания (яркая балка поверх, растёт по z)
                let fillGeometry = SCNBox(width: 1.80, height: 0.66,
                                          length: 1, chamferRadius: 0)
                fillGeometry.materials = [material(color: scaled(color, 1.25),
                                                   emissionFactor: 1.1)]
                let fill = SCNNode(geometry: fillGeometry)
                fill.isHidden = true
                root.addChildNode(fill)
                holdFillNodes[note.id] = fill
                // Яркий торец начала
                let head = box(width: 2.35, height: 1.0, length: 0.85,
                               color: color, emissionFactor: 1.0)
                root.addChildNode(head)
                let headEye = eyeCube(color: color, size: 0.78)
                headEye.position = SCNVector3(0, 0, 0.45)
                root.addChildNode(headEye)
                // Яркий торец конца — «здесь дзинь, открывай»
                let endCap = box(width: 2.15, height: 1.25, length: 0.55,
                                 color: UIColor.white, emissionFactor: 1.0)
                endCap.position = SCNVector3(0, 0, Float(-length))
                root.addChildNode(endCap)
                let endCore = box(width: 1.5, height: 0.8, length: 0.62,
                                  color: color, emissionFactor: 1.1)
                endCore.position = SCNVector3(0, 0, Float(-length))
                root.addChildNode(endCore)
                holdEndCaps[note.id] = endCap
            }
            root.isHidden = true
            noteNodes[note.id] = root
            notesRoot.addChildNode(root)
        }
    }

    private func explode(at position: SCNVector3, color: UIColor) {
        for _ in 0..<14 {
            let size = rng.range(0.13, 0.30)
            let cube = box(width: size, height: size, length: size,
                           color: color, emissionFactor: 1.0)
            cube.position = position
            scene.rootNode.addChildNode(cube)
            let velocity = SCNVector3(Float(rng.range(-3.2, 3.2)),
                                      Float(rng.range(1.2, 5.2)),
                                      Float(rng.range(-1.0, 3.4)))
            particles.append(Particle3D(node: cube, velocity: velocity, birth: Date()))
        }
    }

    // MARK: - Кадр

    @objc private func frameTick() {
        guard let engine = engine else { return }
        let now = engine.currentTime
        let approach = difficulty.approachTime
        let speed = visibleDistance / approach
        let wallNow = Date()

        // Пересоздание нот при смене чарта
        let signature = "\(engine.track?.id ?? "-")|\(engine.notes.count)|" +
            "\(engine.notes.first?.time ?? 0)|\(engine.notes.last?.time ?? 0)|\(difficulty.rawValue)"
        if signature != chartSignature {
            chartSignature = signature
            rebuildNotes(notes: engine.notes, speed: speed)
        }
        if engine.judged.count < prevJudgedCount {
            exploded = [] // рестарт — ноты снова живые
        }
        prevJudgedCount = engine.judged.count

        updateNotes(engine: engine, now: now, approach: approach, speed: speed)
        updateReceptorsAndLanes(engine: engine)
        updateScenery(now: now, speed: speed, wallNow: wallNow)
        updateParticles(wallNow: wallNow)
        updateCamera(engine: engine, wallNow: wallNow)
    }

    private func updateNotes(engine: GameEngine, now: Double,
                             approach: Double, speed: Double) {
        for note in engine.notes {
            guard let node = noteNodes[note.id] else { continue }
            let delta = note.time - now
            let z = -delta * speed
            let endZ = -(note.time + note.holdDuration - now) * speed
            let judgment = engine.judged[note.id]
            let isHit = judgment != nil && judgment != .miss
            let isMissed = judgment == .miss

            let x: Double
            switch note.kind {
            case .left: x = -laneX
            case .right: x = laneX
            case .both, .hold: x = 0
            }

            if isHit {
                if !exploded.contains(note.id) {
                    exploded.insert(note.id)
                    explode(at: SCNVector3(Float(x), Float(noteY), 0),
                            color: uiColor(for: note.kind))
                }
                node.isHidden = true
                continue
            }

            // Видимость: от горизонта, пока конец ноты не ушёл за камеру.
            // Для hold смотрим именно на конец балки: голова проходит
            // мимо камеры в середине удержания, балка должна остаться.
            let visible = endZ > -(visibleDistance + 6) && endZ < 7
            node.isHidden = !visible
            guard visible else { continue }

            let bob = note.kind == .hold ? 0 : sin(now * 4 + Double(note.id) * 1.7) * 0.045
            node.position = SCNVector3(Float(x), Float(noteY + bob), Float(z))

            // Плавное появление: прозрачность и масштаб нарастают
            // на первой трети пути — ноты не вспыхивают резко.
            let p = 1 - delta / approach
            let fade = min(1, max(0, p / 0.30))
            let smoothFade = fade * fade * (3 - 2 * fade)
            node.opacity = CGFloat(isMissed ? 0.30 : smoothFade)
            let grow = 0.55 + 0.45 * min(1, max(0, p / 0.5))
            if note.kind == .hold {
                node.scale = SCNVector3(Float(grow), Float(grow), 1)
            } else {
                node.scale = SCNVector3(Float(grow), Float(grow), Float(grow))
            }

            if note.kind == .hold {
                let holding = engine.holdingNoteId == note.id
                let length = max(1.2, note.holdDuration * speed)
                if let fill = holdFillNodes[note.id] {
                    if holding {
                        let fillLength = max(0.05, engine.holdProgress * length)
                        fill.isHidden = false
                        fill.scale = SCNVector3(1, 1, Float(fillLength))
                        fill.position = SCNVector3(0, 0, Float(-fillLength / 2))
                    } else {
                        fill.isHidden = true
                    }
                }
                holdBeamMaterials[note.id]?.emission.contents =
                    scaled(uiColor(for: .hold), holding ? 1.05 : 0.45)
                // Торец конца пульсирует, когда «дзинь» уже близко
                if let endCap = holdEndCaps[note.id] {
                    let remaining = note.time + note.holdDuration - now
                    let pulse: Double = (holding && remaining < 0.6)
                        ? 1.0 + 0.28 * sin(now * 26) : 1.0
                    endCap.scale = SCNVector3(Float(pulse), Float(pulse), 1)
                }
            }
        }
    }

    private func updateReceptorsAndLanes(engine: GameEngine) {
        let left = engine.leftClosedEffective
        let right = engine.rightClosedEffective
        setReceptor(key: "left", active: left, color: uiColor(for: .left))
        setReceptor(key: "right", active: right, color: uiColor(for: .right))
        setReceptor(key: "both", active: left && right, color: uiColor(for: .both))
        leftLaneMaterial?.emission.contents =
            scaled(uiColor(for: .left), left ? 0.95 : 0.25)
        rightLaneMaterial?.emission.contents =
            scaled(uiColor(for: .right), right ? 0.95 : 0.25)
    }

    private func setReceptor(key: String, active: Bool, color: UIColor) {
        // Мгновенная реакция, без анимаций — глаз закрылся, рамка вспыхнула.
        let scale: Float = active ? 1.20 : 1.0
        receptorNodes[key]?.scale = SCNVector3(scale, scale, 1)
        receptorMaterials[key]?.emission.contents =
            active ? UIColor.white : scaled(color, 0.9)
    }

    private func updateScenery(now: Double, speed: Double, wallNow: Date) {
        let travelled = now * speed
        // Поперечные плитки бегут навстречу
        for (i, tile) in movingTiles.enumerated() {
            let cycle = Double(movingTiles.count) * 3
            var pos = (Double(i) * 3 - travelled).truncatingRemainder(dividingBy: cycle)
            if pos < 0 { pos += cycle }
            tile.position.z = Float(4 - pos)
        }
        // Столбы-кристаллы по бокам
        for pillar in pillars {
            let cycle = 14.0 * 6
            var pos = (Double(pillar.index) * 6 + pillar.offset - travelled)
                .truncatingRemainder(dividingBy: cycle)
            if pos < 0 { pos += cycle }
            pillar.node.position.z = Float(6 - pos)
            // Кристалл медленно крутится
            if let crystal = pillar.node.childNodes.last {
                let angle = Float(wallNow.timeIntervalSince1970 * 0.9)
                    + Float(pillar.index)
                crystal.eulerAngles = SCNVector3(Float.pi / 4, angle, 0)
            }
        }
    }

    private func updateParticles(wallNow: Date) {
        var alive: [Particle3D] = []
        for var particle in particles {
            let age = wallNow.timeIntervalSince(particle.birth)
            if age > 0.6 {
                particle.node.removeFromParentNode()
                continue
            }
            let dt: Float = 1.0 / 60.0
            particle.velocity.y -= 9.5 * dt
            particle.node.position.x += particle.velocity.x * dt
            particle.node.position.y += particle.velocity.y * dt
            particle.node.position.z += particle.velocity.z * dt
            particle.node.eulerAngles.x += dt * 7
            particle.node.eulerAngles.y += dt * 9
            particle.node.opacity = CGFloat(max(0, 1 - age / 0.6))
            alive.append(particle)
        }
        particles = alive
    }

    private func updateCamera(engine: GameEngine, wallNow: Date) {
        let t = wallNow.timeIntervalSince1970
        var x = sin(t * 0.7) * 0.18
        var y = 5.2 + sin(t * 0.9) * 0.12
        // Тряска при промахе
        if let shakeStart = shakeStart {
            let age = wallNow.timeIntervalSince(shakeStart)
            if age < 0.35 {
                let amplitude = 0.30 * (1 - age / 0.35)
                x += rng.range(-amplitude, amplitude)
                y += rng.range(-amplitude, amplitude)
            } else {
                self.shakeStart = nil
            }
        }
        cameraNode.position = SCNVector3(Float(x), Float(y), 7.6)
        cameraNode.look(at: SCNVector3(0, 0.7, -12))
        // Лёгкий FOV-панч от комбо
        let targetFov = 62 + Double(min(engine.combo, 40)) * 0.10
        currentFov += (targetFov - currentFov) * 0.06
        camera.fieldOfView = CGFloat(currentFov)
    }
}
