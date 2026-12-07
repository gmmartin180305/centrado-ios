import Foundation
import ARKit
import UIKit
import simd

enum Grade: Equatable { case none, ok, mid, bad }

struct LiveStatus: Equatable {
    var face: Grade = .none
    var level: Grade = .none
    var front: Grade = .none
    var height: Grade = .none
    var distance: Grade = .none
    var still: Grade = .none
    var distanceCm: Int?
    var message = "Buscando el rostro…"
    var ready = false
}

/// Sesión de ARKit con la cámara TrueDepth: evalúa la postura en vivo y captura una ráfaga con profundidad.
final class FaceCaptureController: NSObject, ObservableObject, ARSessionDelegate {
    enum Phase: Equatable { case live, bursting, processing }

    let session = ARSession()
    @Published private(set) var status = LiveStatus()
    @Published private(set) var holdProgress: Double = 0
    @Published private(set) var phase: Phase = .live
    @Published private(set) var burstProgress: Double = 0

    var mode: CaptureMode = .far
    var autoCapture = true
    var framesTarget = 12
    var onSamples: (([FrameSample], Int) -> Void)?

    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    private var holdStart: TimeInterval?
    private var history: [(t: TimeInterval, p: V3)] = []
    private var samples: [FrameSample] = []
    private var burstStart: TimeInterval?
    private var lastDepthTS: TimeInterval = -1
    private var droppedBlink = 0
    private var savedBrightness: CGFloat?

    func start() {
        guard FaceCaptureController.isSupported else {
            status.message = "Este dispositivo no tiene cámara TrueDepth (Face ID)."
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
        session.delegate = self
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        resetLive()
    }

    func stop() {
        session.pause()
        restoreBrightness()
    }

    func resetLive() {
        phase = .live
        holdStart = nil
        holdProgress = 0
        history = []
        samples = []
        burstStart = nil
        droppedBlink = 0
        burstProgress = 0
    }

    func triggerCapture() {
        guard phase == .live, status.face != .none else { return }
        samples = []
        burstStart = nil
        droppedBlink = 0
        burstProgress = 0
        savedBrightness = UIScreen.main.brightness
        UIScreen.main.brightness = 1
        phase = .bursting
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func restoreBrightness() {
        if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let face = frame.anchors.compactMap { $0 as? ARFaceAnchor }.first { $0.isTracked }
        if phase == .live { evaluate(frame: frame, face: face) }
        if phase == .bursting, let face = face { collect(frame: frame, face: face) }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        var s = status
        s.message = "Error de cámara: \(error.localizedDescription)"
        status = s
    }

    // MARK: Evaluación en vivo

    private func evaluate(frame: ARFrame, face: ARFaceAnchor?) {
        var s = LiveStatus()
        guard let face = face else {
            s.face = .bad
            s.message = "Coloca el rostro frente a la cámara"
            publish(s, hold: false, now: frame.timestamp)
            history = []
            return
        }
        s.face = .ok
        let F = face.transform
        let camPos = frame.camera.transform.translation
        let eyeR = (F * face.rightEyeTransform).translation
        let eyeL = (F * face.leftEyeTransform).translation
        let mid = (eyeR + eyeL) / 2
        let dist = simd_length(camPos - mid)
        let toCam = F.inverse.transformPoint(camPos)
        let yaw = abs(deg(atan2(toCam.x, toCam.z)))
        let pitch = deg(atan2(toCam.y, toCam.z))
        let roll = abs(deg(asin(clampF(simd_dot(F.xAxis, V3(0, 1, 0)), -1, 1))))
        let blinkL = face.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0
        let blinkR = face.blendShapes[.eyeBlinkRight]?.floatValue ?? 0
        let eyesOpen = blinkL < 0.3 && blinkR < 0.3

        let now = frame.timestamp
        history.append((now, mid))
        history.removeAll { now - $0.t > 0.45 }
        var mv: Float = 0
        if let first = history.first { for h in history { mv = Swift.max(mv, simd_length(h.p - first.p)) } }
        let still = history.count > 6 && mv < 0.0015

        let range: ClosedRange<Float> = mode == .far ? 0.33...0.55 : 0.22...0.55
        s.distanceCm = Int((dist * 100).rounded())
        s.distance = range.contains(dist) ? .ok : .mid
        s.level = roll < 2 ? .ok : roll < 4 ? .mid : .bad
        s.front = yaw < 4 ? .ok : yaw < 8 ? .mid : .bad
        s.height = abs(pitch) < 6 ? .ok : abs(pitch) < 12 ? .mid : .bad
        s.still = still ? .ok : .mid

        if dist < range.lowerBound { s.message = "Aléjate un poco" }
        else if dist > range.upperBound { s.message = "Acércate un poco" }
        else if s.height == .bad { s.message = pitch > 0 ? "Baja el celular a la altura de los ojos" : "Sube el celular a la altura de los ojos" }
        else if s.level == .bad { s.message = "Endereza la cabeza" }
        else if s.front == .bad { s.message = "Gira la cara hacia la cámara" }
        else if !eyesOpen { s.message = "Abre bien los ojos" }
        else if s.level == .mid || s.front == .mid || s.height == .mid { s.message = "Casi… mira de frente a la cámara" }
        else if !still { s.message = "Quédate quieto" }
        else {
            s.ready = true
            s.message = mode == .far ? (autoCapture ? "¡Perfecto! Mira la cámara" : "¡Perfecto! Ya puedes capturar")
                                     : "¡Perfecto! Mira la cámara como si leyeras"
        }
        publish(s, hold: s.ready, now: now)
    }

    private func publish(_ s: LiveStatus, hold: Bool, now: TimeInterval) {
        if s != status { status = s }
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

    // MARK: Ráfaga

    private func collect(frame: ARFrame, face: ARFaceAnchor) {
        if burstStart == nil { burstStart = frame.timestamp }
        if frame.timestamp - (burstStart ?? frame.timestamp) > 3.5 { finish(); return }
        guard let dd = frame.capturedDepthData, frame.capturedDepthDataTimestamp != lastDepthTS else { return }
        lastDepthTS = frame.capturedDepthDataTimestamp
        let bl = face.blendShapes[.eyeBlinkLeft]?.floatValue ?? 0
        let br = face.blendShapes[.eyeBlinkRight]?.floatValue ?? 0
        if bl > 0.35 || br > 0.35 { droppedBlink += 1; return }
        guard let luma = GrayImage(luma: frame.capturedImage) else { return }
        let depth = DepthMap(dd)
        let color = ImageUtil.cgImage(from: frame.capturedImage)
        let cam = verifiedCamera(frame: frame, face: face)
        samples.append(FrameSample(time: frame.timestamp, luma: luma, color: color, depth: depth, camera: cam,
                                   face: face.transform, leftEye: face.leftEyeTransform,
                                   rightEye: face.rightEyeTransform, lookAt: face.lookAtPoint))
        burstProgress = Double(samples.count) / Double(framesTarget)
        if samples.count >= framesTarget { finish() }
    }

    /// Comprueba la convención de ejes comparando nuestra proyección con la de ARKit.
    private func verifiedCamera(frame: ARFrame, face: ARFaceAnchor) -> PinholeCamera {
        let res = frame.camera.imageResolution
        let K = frame.camera.intrinsics, T = frame.camera.transform
        let base = PinholeCamera(K: K, T: T, width: Int(res.width), height: Int(res.height))
        let o = face.transform.translation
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
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let s = samples, blinks = droppedBlink
        samples = []
        onSamples?(s, blinks)
    }
}
