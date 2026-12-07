import Foundation
import CoreGraphics
import simd

/// Todo lo que se guarda de un cuadro de la ráfaga (ya copiado fuera de ARKit).
struct FrameSample {
    let time: TimeInterval
    let luma: GrayImage
    let color: CGImage?
    let depth: DepthMap?
    let camera: PinholeCamera
    let face: simd_float4x4        // cara → mundo
    let leftEye: simd_float4x4     // relativo a la cara (ojo izquierdo del paciente = OI)
    let rightEye: simd_float4x4    // relativo a la cara (ojo derecho del paciente = OD)
    let lookAt: V3                 // en coordenadas de la cara
}

struct EngineConfig {
    var crMM: Double = 13.5
    var vertexMM: Double = 12
    var pantoDeg: Double = 8
    var useReflex = true
    var readingCm: Double = 40
    var pdScale: Double = 1
    var measuredPanto: Double?     // medido con el nivel del celular (grados)

    init() {}
    init(_ s: AppSettings) {
        crMM = s.crMM
        vertexMM = s.vertexMM
        pantoDeg = s.pantoDeg
        useReflex = s.centerRef == .reflex
        readingCm = s.readingCm
        pdScale = s.pdScale
    }
}

struct EyeObs {
    enum Method: String { case reflex, limbus, model, manual }
    var pupilPx: V2          // píxel nativo (convención: centro de píxel en enteros)
    var irisRadiusPx: Float
    var method: Method
    var depth: Float         // profundidad del ápice corneal (m)
    var apex: V3             // ápice corneal sobre el rayo de la pupila (mundo)
    var rc: V3               // centro de rotación del ojo (mundo)
}

struct FrameMeasure {
    var farPD: Float
    var monoOD: Float
    var monoOI: Float
    var nearLens: Float      // DP en el plano del lente a la distancia de esta captura
    var distance: Float
    var sharp: Float
    var gazeDeg: Float
    var rollDeg: Float
    var yawDeg: Float
    var pitchDeg: Float
    var meanLight: Float
    var glare: Float
}

struct CaptureResult {
    var mode: CaptureMode
    var farPD: Double        // mm
    var monoOD: Double
    var monoOI: Double
    var nearLens: Double
    var distanceCm: Double
    var spread: Double       // desviación robusta entre cuadros (mm)
    var framesUsed: Int
    var bestSample: FrameSample
    var bestOD: EyeObs
    var bestOI: EyeObs
    var bestMeasure: FrameMeasure
    var warnings: [String]
    var reflexRatio: Double
}

struct RimPoints {
    var found: Set<String> = []
    var bottomOD: V2?, bottomOI: V2?
    var topOD: V2?, topOI: V2?
    var nasalOD: V2?, nasalOI: V2?
    var temporalOD: V2?, temporalOI: V2?
}

struct FrameMetrics {
    var heightOD: Double?, heightOI: Double?
    var vertexOD: Double?, vertexOI: Double?
    var vertexMeasured = false
    var pantoDeg: Double
    var pantoMeasured = false
    var aOD: Double?, aOI: Double?
    var bOD: Double?, bOI: Double?
    var dbl: Double?
}

enum MeasurementEngine {

    // MARK: Un ojo en un cuadro

    static func observe(_ s: FrameSample, right: Bool, cfg: EngineConfig,
                        override: V2? = nil, radiusHint: Float? = nil) -> EyeObs {
        let cam = s.camera
        let E = s.face * (right ? s.rightEye : s.leftEye)
        let c = E.translation
        // El ápice corneal está ~11.5 mm delante del centro del globo, del lado de la cámara.
        let a1 = c + E.zAxis * 0.0115, a2 = c - E.zAxis * 0.0115
        let cornea = cam.depth(of: a1) < cam.depth(of: a2) ? a1 : a2
        let pModel = cam.project(cornea)
        let zModel = cam.depth(of: cornea)
        var radius = radiusHint ?? cam.fx * 0.00585 / Swift.max(zModel, 0.1)
        var px = pModel
        var method = EyeObs.Method.model

        if let o = override {
            px = o
            method = .manual
        } else {
            let h = cam.imageDirection(of: s.face.xAxis, at: cornea)
            let up = cam.imageDirection(of: s.face.yAxis, at: cornea)
            if let fit = EyeDetector.fitLimbus(s.luma, center: pModel, radius: radius, h: h, up: up) {
                px = fit.center
                radius = fit.radius
                method = .limbus
                if cfg.useReflex, let rf = EyeDetector.cornealReflex(s.luma, center: fit.center, radius: fit.radius) {
                    px = rf
                    method = .reflex
                }
            }
        }

        // Profundidad del ápice: piel de los párpados alrededor del ojo (TrueDepth) o, si se ve, la córnea.
        var z = zModel
        if let dm = s.depth {
            let ring0 = dm.values(around: px, imageWidth: cam.width, imageHeight: cam.height,
                                  radius: radius * 1.9, inner: radius * 1.1).filter { abs($0 - zModel) < 0.02 }
            if let m0 = ring0.median() {
                let ring = ring0.filter { abs($0 - m0) < 0.006 }
                if ring.count >= 6, let rm = ring.median() {
                    let inner = dm.values(around: px, imageWidth: cam.width, imageHeight: cam.height,
                                          radius: radius * 0.8, inner: 0).filter { $0 > rm - 0.007 && $0 < rm + 0.002 }
                    if inner.count >= 5, let im = inner.median() { z = im } else { z = rm - 0.0025 }
                }
            }
        }

        // El reflejo corneal es una imagen virtual ~3.9 mm detrás del ápice; el iris/pupila ~3 mm.
        let useReflexDepth = method == .reflex || (method == .manual && cfg.useReflex)
        let featureOffset: Float = useReflexDepth ? 0.0039 : 0.003
        let feature = cam.unproject(px, depth: z + featureOffset)
        let dir = simd_normalize(feature - cam.position)
        let apex = cam.unproject(px, depth: z)
        let rc = apex + dir * Float(cfg.crMM / 1000)
        return EyeObs(pupilPx: px, irisRadiusPx: radius, method: method, depth: z, apex: apex, rc: rc)
    }

    // MARK: Medidas de un cuadro

    static func compose(_ s: FrameSample, od: EyeObs, oi: EyeObs, cfg: EngineConfig) -> FrameMeasure {
        let x = s.face.xAxis
        let origin = s.face.translation
        let camPos = s.camera.position

        let far = abs(simd_dot(od.rc - oi.rc, x))
        let mOD = abs(simd_dot(od.rc - origin, x))
        let mOI = abs(simd_dot(oi.rc - origin, x))

        let sLens = Float((cfg.crMM + cfg.vertexMM) / 1000)
        let lOD = od.rc + simd_normalize(camPos - od.rc) * sLens
        let lOI = oi.rc + simd_normalize(camPos - oi.rc) * sLens
        let nearLens = abs(simd_dot(lOD - lOI, x))

        let mid = (od.apex + oi.apex) / 2
        let dist = simd_length(camPos - mid)

        let look = s.face.transformPoint(s.lookAt)
        let gaze = angleBetween(look - mid, camPos - mid)
        let toCam = s.face.inverse.transformPoint(camPos)
        let yaw = deg(atan2(toCam.x, toCam.z))
        let pitch = deg(atan2(toCam.y, toCam.z))
        let roll = deg(asin(clampF(simd_dot(s.face.xAxis, V3(0, 1, 0)), -1, 1)))

        let r = Swift.max(od.irisRadiusPx, oi.irisRadiusPx)
        let xs = [od.pupilPx.x, oi.pupilPx.x], ys = [od.pupilPx.y, oi.pupilPx.y]
        let rect = IRect(x0: Int(xs.min()! - 2 * r), y0: Int(ys.min()! - 2 * r),
                         x1: Int(xs.max()! + 2 * r), y1: Int(ys.max()! + 2 * r))
        let sharp = EyeDetector.sharpness(s.luma, rect: rect)
        let lg1 = EyeDetector.lightAndGlare(s.luma, center: od.pupilPx, radius: od.irisRadiusPx)
        let lg2 = EyeDetector.lightAndGlare(s.luma, center: oi.pupilPx, radius: oi.irisRadiusPx)

        return FrameMeasure(farPD: far, monoOD: mOD, monoOI: mOI, nearLens: nearLens, distance: dist,
                            sharp: sharp, gazeDeg: gaze, rollDeg: roll, yawDeg: yaw, pitchDeg: pitch,
                            meanLight: (lg1.mean + lg2.mean) / 2, glare: Swift.max(lg1.glare, lg2.glare))
    }

    // MARK: Ráfaga completa

    static func aggregate(_ samples: [FrameSample], cfg: EngineConfig, mode: CaptureMode, droppedBlink: Int) -> CaptureResult? {
        struct Item { let sample: FrameSample; let od: EyeObs; let oi: EyeObs; let m: FrameMeasure }
        var items: [Item] = []
        for s in samples {
            let od = observe(s, right: true, cfg: cfg)
            let oi = observe(s, right: false, cfg: cfg)
            items.append(Item(sample: s, od: od, oi: oi, m: compose(s, od: od, oi: oi, cfg: cfg)))
        }
        guard items.count >= 3 else { return nil }
        // Descarta cuadros borrosos o con la mirada desviada antes de promediar (si quedan suficientes).
        if items.count >= 6, let sharpMed = items.map({ $0.m.sharp }).median() {
            let good = items.filter { $0.m.sharp >= sharpMed * 0.6 && $0.m.gazeDeg < 12 }
            if good.count >= 5 { items = good }
        }
        let fars = items.map { $0.m.farPD }
        guard let med = fars.median(), let mad = fars.mad() else { return nil }
        let tol = Swift.max(0.0004, 3 * 1.4826 * mad)
        let inl = items.filter { abs($0.m.farPD - med) <= tol }
        guard inl.count >= 3, let best = inl.max(by: { $0.m.sharp < $1.m.sharp }) else { return nil }

        func mm(_ f: (FrameMeasure) -> Float) -> Double { Double(inl.map { f($0.m) }.median() ?? 0) * 1000 }
        func avg(_ f: (FrameMeasure) -> Float) -> Float { inl.map { f($0.m) }.mean() ?? 0 }
        let scale = cfg.pdScale
        let spread = Double(1.4826 * (inl.map { $0.m.farPD }.mad() ?? 0)) * 1000

        var warns: [String] = []
        let methods = inl.flatMap { [$0.od.method, $0.oi.method] }
        let reflexRatio = Double(methods.filter { $0 == .reflex }.count) / Double(methods.count)
        let modelCount = methods.filter { $0 == .model }.count
        if modelCount > methods.count / 3 {
            warns.append("En varias fotos no se encontró bien el iris. Revisa los puntos de las pupilas.")
        } else if cfg.useReflex && reflexRatio < 0.5 {
            warns.append("No siempre se vio el reflejo corneal; en esos cuadros se usó el centro del iris.")
        }
        if spread > 0.35 { warns.append(String(format: "Las fotos de la ráfaga variaron ±%.1f mm. Repite con el paciente más quieto.", spread)) }
        if avg({ $0.gazeDeg }) > 7 { warns.append("El paciente parecía no mirar directo a la cámara.") }
        if abs(avg({ $0.rollDeg })) > 3 { warns.append("La cabeza estaba inclinada hacia un lado.") }
        if abs(avg({ $0.yawDeg })) > 5 { warns.append("La cabeza estaba girada; las monoculares pueden variar.") }
        if abs(avg({ $0.pitchDeg })) > 10 { warns.append("La cámara no estaba a la altura de los ojos; las alturas pueden variar.") }
        if avg({ $0.meanLight }) < 45 { warns.append("Poca luz sobre los ojos.") }
        if avg({ $0.glare }) > 0.06 { warns.append("Hay reflejos del lente sobre la pupila. Inclina un poco el armazón o cambia la luz.") }
        if droppedBlink > 2 { warns.append("Hubo parpadeos durante la captura.") }
        let distCm = Double(avg({ $0.distance })) * 100
        // Verificación cruzada con el modelo 3D de la cara de ARKit (detecta errores grandes de marcado).
        let eyeModelPD = Double(abs(best.sample.rightEye.translation.x - best.sample.leftEye.translation.x)) * 1000
        if mode == .far && eyeModelPD > 40 && abs(mm({ $0.farPD }) - eyeModelPD) > 5 {
            warns.append(String(format: "La DP medida (%.1f) difiere %.1f mm del modelo 3D de la cara. Revisa los puntos de las pupilas.", mm({ $0.farPD }), abs(mm({ $0.farPD }) - eyeModelPD)))
        }
        if mode == .far && (distCm < 30 || distCm > 60) { warns.append(String(format: "Distancia poco común (%.0f cm).", distCm)) }

        return CaptureResult(mode: mode,
                             farPD: mm({ $0.farPD }) * scale,
                             monoOD: mm({ $0.monoOD }) * scale,
                             monoOI: mm({ $0.monoOI }) * scale,
                             nearLens: mm({ $0.nearLens }) * scale,
                             distanceCm: distCm,
                             spread: spread,
                             framesUsed: inl.count,
                             bestSample: best.sample, bestOD: best.od, bestOI: best.oi, bestMeasure: best.m,
                             warnings: warns, reflexRatio: reflexRatio)
    }

    // MARK: Armazón en 3D

    static func suggestRims(_ s: FrameSample, od: EyeObs, oi: EyeObs) -> RimPoints {
        let cam = s.camera
        let pd = simd_length(od.pupilPx - oi.pupilPx)
        guard pd > 10 else { return RimPoints() }
        let up = cam.imageDirection(of: s.face.yAxis, at: (od.apex + oi.apex) / 2)
        var r = RimPoints()
        func find(_ eye: EyeObs, _ other: EyeObs, _ tag: String) -> (V2, V2, V2, V2) {
            let o = eye.pupilPx
            let nasal = simd_normalize(other.pupilPx - o)
            let hw = Swift.max(2, 0.03 * pd)
            let b = EyeDetector.edgeSearch(s.luma, origin: o, dir: -up, from: 0.17 * pd, to: 0.75 * pd, halfWidth: hw, preferNear: true)
            let t = EyeDetector.edgeSearch(s.luma, origin: o, dir: up, from: 0.22 * pd, to: 0.9 * pd, halfWidth: hw, preferNear: true)
            let n = EyeDetector.edgeSearch(s.luma, origin: o, dir: nasal, from: 0.18 * pd, to: 0.48 * pd, halfWidth: hw, preferNear: true)
            let tm = EyeDetector.edgeSearch(s.luma, origin: o, dir: -nasal, from: 0.3 * pd, to: 0.95 * pd, halfWidth: hw, preferNear: true)
            if b != nil { r.found.insert("bottom" + tag) }
            if t != nil { r.found.insert("top" + tag) }
            if n != nil { r.found.insert("nasal" + tag) }
            if tm != nil { r.found.insert("temporal" + tag) }
            return (o - up * (b ?? 0.36 * pd),
                    o + up * (t ?? 0.4 * pd),
                    o + nasal * (n ?? 0.3 * pd),
                    o - nasal * (tm ?? 0.55 * pd))
        }
        let a = find(od, oi, "OD"), b = find(oi, od, "OI")
        r.bottomOD = a.0; r.topOD = a.1; r.nasalOD = a.2; r.temporalOD = a.3
        r.bottomOI = b.0; r.topOI = b.1; r.nasalOI = b.2; r.temporalOI = b.3
        return r
    }

    static func frameMetrics(_ s: FrameSample, od: EyeObs, oi: EyeObs, rims: RimPoints, cfg: EngineConfig) -> FrameMetrics {
        let cam = s.camera
        let x = s.face.xAxis, y = s.face.yAxis, z = s.face.zAxis
        let apexMid = (od.apex + oi.apex) / 2
        let zApex = (od.depth + oi.depth) / 2

        // Profundidad del aro: lo más cercano a la cámara alrededor del punto (el armazón está delante de la cara).
        func rim3D(_ p: V2?) -> V3? {
            guard let p = p, let dm = s.depth else { return nil }
            let vals = dm.values(around: p, imageWidth: cam.width, imageHeight: cam.height,
                                 radius: Swift.max(6, od.irisRadiusPx * 0.35), inner: 0)
            let near = vals.filter { $0 < zApex - 0.004 && $0 > zApex - 0.03 }
            guard near.count >= 3, let zr = near.median() else { return nil }
            return cam.unproject(p, depth: zr)
        }
        let bottoms = [rim3D(rims.bottomOD), rim3D(rims.bottomOI)].compactMap { $0 }
        let tops = [rim3D(rims.topOD), rim3D(rims.topOI)].compactMap { $0 }
        let sides = [rim3D(rims.nasalOD), rim3D(rims.nasalOI), rim3D(rims.temporalOD), rim3D(rims.temporalOI)].compactMap { $0 }
        let all = bottoms + tops + sides

        let defPanto = Float(cfg.pantoDeg) * .pi / 180
        var n = simd_normalize(z * cos(defPanto) - y * sin(defPanto))
        var p0 = apexMid + z * Float(cfg.vertexMM / 1000)
        var vertexMeasured = false
        var pantoMeasured = false

        if let lp = cfg.measuredPanto {
            // Pantoscópico medido con el nivel: el plano del armazón se orienta con ese ángulo
            // (respecto a la vertical) y solo su posición sale de la profundidad.
            let up = V3(0, 1, 0)
            var zh = z - up * simd_dot(z, up)
            if simd_length(zh) < 1e-3 { zh = z }
            zh = simd_normalize(zh)
            let r = Float(lp) * .pi / 180
            let fwd: V3 = zh * cos(r)
            let tilt: V3 = up * sin(r)
            n = simd_normalize(fwd - tilt)
            pantoMeasured = true
            if !all.isEmpty {
                var m = V3(0, 0, 0)
                for P in all { m += P }
                p0 = m / Float(all.count)
                vertexMeasured = true
            }
        } else if !bottoms.isEmpty && !tops.isEmpty && all.count >= 3 {
            // Plano z = a·x + b·y + c en coordenadas de la cara (mínimos cuadrados).
            var A = simd_double3x3(0)
            var B = simd_double3(0, 0, 0)
            for P in all {
                let q = P - apexMid
                let u = Double(simd_dot(q, x)), v = Double(simd_dot(q, y)), w = Double(simd_dot(q, z))
                let row = simd_double3(u, v, 1)
                A += simd_double3x3(rows: [row * u, row * v, row])
                B += row * w
            }
            if abs(A.determinant) > 1e-12 {
                let sol = A.inverse * B
                let a = Float(sol.x), b = Float(sol.y), c = Float(sol.z)
                n = simd_normalize(-a * x - b * y + z)
                p0 = apexMid + z * c
                vertexMeasured = true
                pantoMeasured = true
            }
        } else if !all.isEmpty {
            var m = V3(0, 0, 0)
            for P in all { m += P }
            p0 = m / Float(all.count)
            vertexMeasured = true
        }

        // Pantoscópico respecto a la vertical (gravedad).
        let pantoW = pantoMeasured ? Double(-deg(asin(clampF(simd_dot(n, V3(0, 1, 0)), -1, 1)))) : cfg.pantoDeg
        let hAx = simd_normalize(x - n * simd_dot(x, n))
        let vAx = simd_normalize(y - n * simd_dot(y, n))
        let camPos = cam.position

        func onPlane(_ px: V2?) -> V3? {
            guard let px = px else { return nil }
            return intersect(origin: camPos, direction: cam.rayDirection(px), planePoint: p0, normal: n)
        }
        func vertex(_ e: EyeObs) -> Double? {
            guard let p = intersect(origin: e.apex, direction: simd_normalize(camPos - e.apex), planePoint: p0, normal: n) else { return nil }
            return Double(simd_length(p - e.apex)) * 1000
        }
        func height(_ e: EyeObs, _ bottom: V2?) -> Double? {
            guard let b = onPlane(bottom),
                  let f = intersect(origin: e.rc, direction: simd_normalize(camPos - e.rc), planePoint: p0, normal: n) else { return nil }
            return Double(simd_dot(f - b, vAx)) * 1000
        }
        func span(_ p: V2?, _ q: V2?, _ axis: V3) -> Double? {
            guard let a = onPlane(p), let b = onPlane(q) else { return nil }
            return Double(abs(simd_dot(a - b, axis))) * 1000
        }

        var fm = FrameMetrics(pantoDeg: pantoW)
        fm.vertexMeasured = vertexMeasured
        fm.pantoMeasured = pantoMeasured
        fm.vertexOD = vertex(od)
        fm.vertexOI = vertex(oi)
        fm.heightOD = height(od, rims.bottomOD)
        fm.heightOI = height(oi, rims.bottomOI)
        fm.aOD = span(rims.nasalOD, rims.temporalOD, hAx)
        fm.aOI = span(rims.nasalOI, rims.temporalOI, hAx)
        fm.bOD = span(rims.topOD, rims.bottomOD, vAx)
        fm.bOI = span(rims.topOI, rims.bottomOI, vAx)
        fm.dbl = span(rims.nasalOD, rims.nasalOI, hAx)
        return fm
    }

    /// DP de cerca en el plano del lente para una distancia de lectura (mm desde la córnea).
    static func nearPD(monoOD: Double, monoOI: Double, readingMM: Double, crMM: Double, vertexMM: Double) -> Double {
        let s = crMM + vertexMM
        return (monoOD + monoOI) * (1 - s / (readingMM + crMM))
    }
}
