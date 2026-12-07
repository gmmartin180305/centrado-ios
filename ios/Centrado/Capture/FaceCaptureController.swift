import Foundation
import ARKit
import AVFoundation
import UIKit
import simd

enum Grade: Equatable { case none, ok, mid, bad }

struct LiveStatus: Equatable {
    var face: Grade = .none
    var level: Grade = .none
    var front: Grade = .none
    var height: Grade = .none
    var distance: Grade = .none
    var gaze: Grade = .none
    var still: Grade = .none
    var distanceCm: Int?
    var message = "Buscando el rostro…"
    var ready = false
}

/// Captura con cualquiera de las dos cámaras:
/// - Frontal: ARKit con la cámara TrueDepth (Face ID). La pantalla mira al paciente.
/// - Trasera: ARKit con LiDAR + Vision. La pantalla mira al óptico, que sostiene el celular.
final class FaceCaptureController: NSObject, ObservableObject, ARSessionDelegate {
    enum Phase: Equatable { case live, bursting, processing }

    let session = ARSession()
    @Published private(set) var status = LiveStatus()
    @Published private(set) var holdProgress: Double = 0
    @Published private(set) var phase: Phase = .live
    @Published private(set) var burstProgress: Double = 0
    @Published private(set) var source: CaptureSource = .front

    var mode: CaptureMode = .far
    var autoCapture = true
    var voiceEnabled = true
    var rearLight = true
    var framesTarget = 16
    var onSamples: (([FrameSample], Int) -> Void)?

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    static var rearSupported: Bool { ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) }
    static var anySupported: Bool { isSupported || rearSupported }

    private var holdStart: TimeInterval?
    private var history: [(t: TimeInterval, p: V3)] = []
    private var samples: [FrameSample] = []
    private var burstStart: TimeInterval?
    private var lastDepthTS: TimeInterval = -1
    private var droppedBlink = 0
    private var savedBrightness: CGFloat?
    private var running = false

    // Cámara trasera
    private struct RawRear {
        let time: TimeInterval
        let luma: GrayImage
        let color: CGImage?
        let depth: DepthMap?
        let camera: PinholeCamera
    }
    private let visionQueue = DispatchQueue(label: "centrado.vision", qos: .userInitiated)
    private var visionBusy = false
    private var lastVision: TimeInterval = 0
    private var rearOrientation: CGImagePropertyOrientation?
    private var raw: [RawRear] = []
    private var lastRawTime: TimeInterval = 0

    func configure(source s: CaptureSource) {
        source = (s == .rear && !Self.rearSupported) ? .front : s
        if source == .front && !Self.isSupported && Self.rearSupported { source = .rear }
    }

    func start() {
        session.delegate = self
        if source == .rear {
            guard Self.rearSupported else {
                status = LiveStatus(message: "Este dispositivo no tiene LiDAR. Usa la cámara frontal.")
                return
            }
            let config = ARWorldTrackingConfiguration()
            config.frameSemantics = ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
                ? [.smoothedSceneDepth] : [.sceneDepth]
            let formats = ARWorldTrackingConfiguration.supportedVideoFormats.filter {
                abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3.0) < 0.02 && $0.imageResolution.width <= 1920
            }
            if let best = formats.max(by: { $0.imageResolution.width < $1.imageResolution.width }) {
                config.videoFormat = best
            }
            config.isAutoFocusEnabled = true
            session.run(config, options: [.resetTracking, .removeExistingAnchors])
        } else {
            guard Self.isSupported else {
                status = LiveStatus(message: "Este dispositivo no tiene cámara TrueDepth (Face ID).")
                return
            }
            let config = ARFaceTrackingConfiguration()
            config.maximumNumberOfTrackedFaces = 1
            config.isLightEstimationEnabled = false
            let formats = ARFaceTrackingConfiguration.supportedVideoFormats
            let fourThree = formats.filter { abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3.0) < 0.02 }
            if let best = (fourThree.isEmpty ? formats : fourThree).max(by: { $0.imageResolution.width < $1.imageResolution.width }) {
                config.videoFormat = best
            }
            session.run(config, options: [.resetTracking, .removeExistingAnchors])
        }
        running = true
        resetLive()
    }

    func stop() {
        if running { session.pause() }
        running = false
        restoreBrightness()
        setTorch(false)
        Voice.shared.stop()
    }

    /// Cambia entre la cámara frontal y la trasera sin salir de la captura.
    func flip() {
        let next: CaptureSource = source == .front ? .rear : .front
        stop()
        configure(source: next)
        status = LiveStatus()
        start()
        if voiceEnabled {
            Voice.shared.say(source == .rear ? "Cámara trasera. Apunta a la cara del paciente." : "Cámara frontal.", force: true)
        }
    }

    func resetLive() {
        phase = .live
        holdStart = nil
        holdProgress = 0
        history = []
        samples = []
        raw = []
        burstStart = nil
        droppedBlink = 0
        burstProgress = 0
    }

    func triggerCapture() {
        guard phase == .live, status.face == .ok else { return }
        samples = []
        raw = []
        burstStart = nil
        droppedBlink = 0
        burstProgress = 0
        if source == .front {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1
        } else if rearLight {
            setTorch(true)
        }
        phase = .bursting
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if voiceEnabled {
            Voice.shared.say(source == .front ? "No te muevas. Mira la cámara." : "Capturando. Que mire la luz.", force: true)
        }
    }

    private func restoreBrightness() {
        if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
    }

    /// Luz trasera tenue: sirve de punto de fijación y produce el reflejo corneal junto a la lente.
    private func setTorch(_ on: Bool) {
        guard let d = AVCaptureDevice.default(for: .video), d.hasTorch else { return }
        do {
            try d.lockForConfiguration()
            if on { try d.setTorchModeOn(level: 0.25) } else if d.torchMode != .off { d.torchMode = .off }
            d.unlockForConfiguration()
        } catch {}
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if source == .rear {
            if phase == .live { evaluateRear(frame) }
            if phase == .bursting { collectRear(frame) }
            return
        }
        let face = frame.anchors.compactMap { $0 as? ARFaceAnchor }.first { $0.isTracked }
        if phase == .live { evaluateFront(frame: frame, face: face) }
        if phase == .bursting, let face = face { collectFront(frame: frame, face: face) }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        var s = status
        s.message = "Error de cámara: \(error.localizedDescription)"
        status = s
    }

    // MARK: Evaluación en vivo (común)

    private struct Pose {
        var dist: Float
        var yaw: Float
        var pitch: Float
        var roll: Float
        var eyesOpen: Bool
        var gaze: Float?
        var mid: V3
    }

    private func grade(_ p: Pose, now: TimeInterval) {
        var s = LiveStatus()
        s.face = .ok
        let rear = source == .rear
        history.append((now, p.mid))
        history.removeAll { now - $0.t > 0.45 }
        var mv: Float = 0
        if let first = history.first { for h in history { mv = Swift.max(mv, simd_length(h.p - first.p)) } }
        let still = history.count > (rear ? 3 : 6) && mv < (rear ? 0.004 : 0.0015)

        let range: ClosedRange<Float> = mode == .far ? 0.33...0.55 : 0.22...0.55
        s.distanceCm = Int((p.dist * 100).rounded())
        s.distance = range.contains(p.dist) ? .ok : .mid
        s.level = p.roll < 2 ? .ok : p.roll < 4 ? .mid : .bad
        s.front = p.yaw < 4 ? .ok : p.yaw < 8 ? .mid : .bad
        s.height = abs(p.pitch) < 6 ? .ok : abs(p.pitch) < 12 ? .mid : .bad
        s.still = still ? .ok : .mid
        if let g = p.gaze { s.gaze = g < 8 ? .ok : g < 14 ? .mid : .bad } else { s.gaze = .none }

        if p.dist < range.lowerBound { s.message = rear ? "Aleja un poco el celular" : "Aléjate un poco" }
        else if p.dist > range.upperBound { s.message = rear ? "Acerca un poco el celular" : "Acércate un poco" }
        else if s.height == .bad { s.message = p.pitch > 0 ? "Baja el celular a la altura de los ojos" : "Sube el celular a la altura de los ojos" }
        else if s.level == .bad { s.message = rear ? "Pídele que enderece la cabeza" : "Endereza la cabeza" }
        else if s.front == .bad { s.message = rear ? "Ponte justo enfrente del paciente" : "Gira la cara hacia la cámara" }
        else if !p.eyesOpen { s.message = rear ? "Pídele que abra bien los ojos" : "Abre bien los ojos" }
        else if s.gaze == .bad { s.message = "Mira directo a la cámara" }
        else if s.level == .mid || s.front == .mid || s.height == .mid {
            s.message = rear ? "Casi… celular de frente a su cara" : "Casi… mira de frente a la cámara"
        }
        else if !still { s.message = rear ? "Que no se mueva" : "Quédate quieto" }
        else {
            s.ready = true
            if rear { s.message = "¡Perfecto! Que mire la cámara" }
            else if mode == .far { s.message = autoCapture ? "¡Perfecto! Mira la cámara" : "¡Perfecto! Ya puedes capturar" }
            else { s.message = "¡Perfecto! Mira la cámara como si leyeras" }
        }
        publish(s, hold: s.ready, now: now)
    }

    private func noFace(_ msg: String, now: TimeInterval) {
        var s = LiveStatus()
        s.face = .bad
        s.message = msg
        history = []
        publish(s, hold: false, now: now)
    }

    private func publish(_ s: LiveStatus, hold: Bool, now: TimeInterval) {
        if s != status {
            if s.ready && !status.ready { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            if voiceEnabled && s.message != status.message && phase == .live { Voice.shared.say(s.message) }
            status = s
        }
        guard autoCapture else { if holdProgress != 0 { holdProgress = 0 }; return }
        if hold {
            if holdStart == nil { holdStart = now }
            let p = Swift.min(1, (now - (holdStart ?? now)) / 1.0)
            if abs(p - holdProgress) > 0.02 || p == 1 { holdProgress = p }
            if p >= 1 { holdStart = nil; triggerCapture() }
        } else {
            holdStart = nil
            if holdProgress != 0 { holdProgress = 0 }
        }
    }

    // MARK: Cámara frontal (TrueDepth)

    private func evaluateFront(frame: ARFrame, face: ARFaceAnchor?) {
        guard let face = face else { noFace("Coloca el rostro frente a la cámara", now: frame.timestamp); return }
        let F = face.transform
        let camPos = frame.camera.transform.translation
        let eyeR = (F * face.rightEyeTransform).translation
        let eyeL = (F * face.leftEyeTransform).translation
        let mid = (eyeR + eyeL) / 2
        let toCam = F.inverse.transformPoint(camPos)
        let blinkL = face.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0
        let blinkR = face.blendShapes[.eyeBlinkRight]?.floatValue ?? 0
        let look = F.transformPoint(face.lookAtPoint)
        let p = Pose(dist: simd_length(camPos - mid),
                     yaw: abs(deg(atan2(toCam.x, toCam.z))),
                     pitch: deg(atan2(toCam.y, toCam.z)),
                     roll: abs(deg(asin(clampF(simd_dot(F.xAxis, V3(0, 1, 0)), -1, 1)))),
                     eyesOpen: blinkL < 0.3 && blinkR < 0.3,
                     gaze: angleBetween(look - mid, camPos - mid),
                     mid: mid)
        grade(p, now: frame.timestamp)
    }

    private func collectFront(frame: ARFrame, face: ARFaceAnchor) {
        if burstStart == nil { burstStart = frame.timestamp }
        if frame.timestamp - (burstStart ?? frame.timestamp) > 4.5 { finish(); return }
        guard let dd = frame.capturedDepthData, frame.capturedDepthDataTimestamp != lastDepthTS else { return }
        lastDepthTS = frame.capturedDepthDataTimestamp
        let bl = face.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0
        let br = face.blendShapes[.eyeBlinkRight]?.floatValue ?? 0
        if bl > 0.35 || br > 0.35 { droppedBlink += 1; return }
        guard let luma = GrayImage(luma: frame.capturedImage) else { return }
        let depth = DepthMap(dd)
        let color = ImageUtil.cgImage(from: frame.capturedImage)
        let cam = verifiedCamera(frame: frame, point: face.transform.translation)
        samples.append(FrameSample(time: frame.timestamp, luma: luma, color: color, depth: depth, camera: cam,
                                   face: face.transform, leftEye: face.leftEyeTransform,
                                   rightEye: face.rightEyeTransform, lookAt: face.lookAtPoint))
        burstProgress = Double(samples.count) / Double(framesTarget)
        if samples.count >= framesTarget { finish() }
    }

    // MARK: Cámara trasera (LiDAR + Vision)

    private func rearCamera(_ frame: ARFrame) -> PinholeCamera {
        let T = frame.camera.transform
        let forward: V3 = T.zAxis * Float(-0.4)
        let right: V3 = T.xAxis * Float(0.05)
        let upward: V3 = T.yAxis * Float(0.03)
        var ahead: V3 = T.translation
        ahead += forward
        ahead += right
        ahead += upward
        return verifiedCamera(frame: frame, point: ahead)
    }

    private func evaluateRear(_ frame: ARFrame) {
        guard !visionBusy, frame.timestamp - lastVision >= 0.08 else { return }
        guard let dd = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        lastVision = frame.timestamp
        visionBusy = true
        let pb = frame.capturedImage
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        let depth = DepthMap(pixelBuffer: dd.depthMap, confidence: dd.confidenceMap)
        let cam = rearCamera(frame)
        let pref = rearOrientation
        let now = frame.timestamp
        visionQueue.async { [weak self] in
            let lm = RearFace.detect(pixelBuffer: pb, cgImage: nil, width: W, height: H, preferred: pref)
            let pose = lm.flatMap { RearFace.pose(depth: depth, camera: cam, lm: $0) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.visionBusy = false
                guard self.phase == .live, self.source == .rear else { return }
                self.applyRear(lm, pose: pose, cam: cam, now: now)
            }
        }
    }

    private func applyRear(_ lm: RearLandmarks?, pose: RearPose?, cam: PinholeCamera, now: TimeInterval) {
        guard let lm = lm else { noFace("Apunta la cámara a la cara del paciente", now: now); return }
        rearOrientation = lm.orientation
        guard let p = pose else { noFace("Acerca el celular a unos 40 cm de su cara", now: now); return }
        let camPos = cam.position
        let toCam = p.F.inverse.transformPoint(camPos)
        let live = Pose(dist: simd_length(camPos - p.mid),
                        yaw: abs(deg(atan2(toCam.x, toCam.z))),
                        pitch: deg(atan2(toCam.y, toCam.z)),
                        roll: abs(deg(asin(clampF(simd_dot(p.F.xAxis, V3(0, 1, 0)), -1, 1)))),
                        eyesOpen: Swift.min(lm.openOD, lm.openOI) > 0.16,
                        gaze: nil,
                        mid: p.mid)
        grade(live, now: now)
    }

    private func collectRear(_ frame: ARFrame) {
        if burstStart == nil { burstStart = frame.timestamp }
        let t = frame.timestamp - (burstStart ?? frame.timestamp)
        if t > 5 { finish(); return }
        // Espera a que la luz y la exposición se estabilicen.
        guard t > (rearLight ? 0.35 : 0.05), frame.timestamp - lastRawTime >= 0.07 else { return }
        guard let dd = frame.smoothedSceneDepth ?? frame.sceneDepth, let luma = GrayImage(luma: frame.capturedImage) else { return }
        lastRawTime = frame.timestamp
        raw.append(RawRear(time: frame.timestamp, luma: luma,
                           color: ImageUtil.cgImage(from: frame.capturedImage),
                           depth: DepthMap(pixelBuffer: dd.depthMap, confidence: dd.confidenceMap),
                           camera: rearCamera(frame)))
        burstProgress = Double(raw.count) / Double(framesTarget)
        if raw.count >= framesTarget { finish() }
    }

    // MARK: Comunes

    /// Comprueba la convención de ejes comparando nuestra proyección con la de ARKit.
    private func verifiedCamera(frame: ARFrame, point o: V3) -> PinholeCamera {
        let res = frame.camera.imageResolution
        let K = frame.camera.intrinsics, T = frame.camera.transform
        let base = PinholeCamera(K: K, T: T, width: Int(res.width), height: Int(res.height))
        let ref = frame.camera.projectPoint(o, orientation: .landscapeRight, viewportSize: res)
        let refP = V2(Float(ref.x), Float(ref.y))
        let mine = base.project(o)
        guard refP.x > 0, refP.y > 0, refP.x < Float(res.width), refP.y < Float(res.height),
              simd_length(refP - mine) > 8 else { return base }
        let sx: Float = (refP.x - base.cx) * (mine.x - base.cx) < 0 ? -1 : 1
        let sy: Float = (refP.y - base.cy) * (mine.y - base.cy) < 0 ? -1 : 1
        return PinholeCamera(K: K, T: T, width: Int(res.width), height: Int(res.height), sx: sx, sy: sy)
    }

    private func finish() {
        guard phase == .bursting else { return }
        phase = .processing
        restoreBrightness()
        setTorch(false)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if source == .front {
            let s = samples, blinks = droppedBlink
            samples = []
            onSamples?(s, blinks)
            return
        }
        let raws = raw, pref = rearOrientation
        raw = []
        visionQueue.async { [weak self] in
            var out: [FrameSample] = []
            var blinks = 0
            for r in raws {
                guard let cg = r.color,
                      let lm = RearFace.detect(pixelBuffer: nil, cgImage: cg, width: cg.width, height: cg.height, preferred: pref)
                else { continue }
                if Swift.min(lm.openOD, lm.openOI) < 0.16 { blinks += 1; continue }
                if let s = RearFace.sample(time: r.time, luma: r.luma, color: r.color, depth: r.depth, camera: r.camera, lm: lm) {
                    out.append(s)
                }
            }
            DispatchQueue.main.async { self?.onSamples?(out, blinks) }
        }
    }
}
