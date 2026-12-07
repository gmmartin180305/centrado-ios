import Foundation
import CoreMotion

/// Inclinómetro para el ángulo pantoscópico.
/// El celular se apoya por detrás sobre el aro (arriba y abajo) con el paciente en postura natural.
/// El ángulo es la inclinación de la pantalla respecto a la vertical: no depende de cómo se gire
/// el celular dentro de su propio plano, así que no hace falta sostenerlo perfectamente derecho.
final class TiltMeter: ObservableObject {
    @Published private(set) var angle: Double = 0          // grados; + = parte baja del aro hacia la cara
    @Published private(set) var steady: Double = 0         // 0…1 avance hacia la lectura fija
    @Published private(set) var upright = false            // el celular está más o menos vertical
    @Published private(set) var reading: Double?           // último valor fijado
    @Published private(set) var noise: Double = 0          // desviación de la última ventana (°)

    var offset: Double = 0
    var onLock: ((Double) -> Void)?

    private let manager = CMMotionManager()
    private var buffer: [(t: Double, a: Double)] = []
    private var steadySince: Double?
    private var lastPublish: Double = 0

    var available: Bool { manager.isDeviceMotionAvailable }

    /// Ángulo crudo (sin calibración) a partir del vector de gravedad en coordenadas del celular.
    static func rawAngle(_ g: CMAcceleration) -> Double {
        asin(max(-1, min(1, -g.z))) * 180 / .pi
    }

    var rawNow: Double { angle + offset }

    func start() {
        reset()
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 100
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] m, _ in
            guard let self = self, let m = m else { return }
            self.update(m.gravity, t: m.timestamp)
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    func reset() {
        reading = nil
        buffer = []
        steadySince = nil
        steady = 0
    }

    private func update(_ g: CMAcceleration, t: Double) {
        let a = Self.rawAngle(g) - offset
        buffer.append((t, a))
        buffer.removeAll { t - $0.t > 1.5 }
        let isUpright = abs(g.z) < 0.6 && hypot(g.x, g.y) > 0.75

        if t - lastPublish > 1.0 / 30 {
            lastPublish = t
            // Valor mostrado suavizado (último cuarto de segundo).
            let recent = buffer.filter { t - $0.t <= 0.25 }.map { $0.a }
            angle = recent.isEmpty ? a : recent.reduce(0, +) / Double(recent.count)
            if upright != isUpright { upright = isUpright }
        }
        guard reading == nil else { return }

        let win = buffer.filter { t - $0.t <= 1.0 }.map { $0.a }
        guard isUpright, win.count >= 60 else { steadySince = nil; if steady != 0 { steady = 0 }; return }
        let mean = win.reduce(0, +) / Double(win.count)
        let sd = sqrt(win.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(win.count))
        noise = sd
        if sd < 0.2 && abs(mean) < 35 {
            if steadySince == nil { steadySince = t }
            steady = min(1, (t - (steadySince ?? t)) / 1.2)
            if steady >= 1 {
                // Promedio robusto del último segundo.
                let sorted = win.sorted()
                let cut = sorted.count / 10
                let core = Array(sorted[cut..<(sorted.count - cut)])
                let value = core.reduce(0, +) / Double(core.count)
                reading = value
                onLock?(value)
            }
        } else {
            steadySince = nil
            steady = 0
        }
    }
}
