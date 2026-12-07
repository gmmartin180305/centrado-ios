import SwiftUI
import UIKit
import simd

enum MarkStep: String, CaseIterable, Identifiable {
    case pupilOD, pupilOI, bottomOD, bottomOI, nasalOD, temporalOD, topOD, nasalOI, temporalOI, topOI
    var id: String { rawValue }

    var isPupil: Bool { self == .pupilOD || self == .pupilOI }
    var eye: String { rawValue.hasSuffix("OD") ? "OD" : "OI" }
    var rimKey: String { rawValue.replacingOccurrences(of: "pupil", with: "") }

    var title: String {
        switch self {
        case .pupilOD, .pupilOI: return "Centro de la pupila \(eye)"
        case .bottomOD, .bottomOI: return "Parte más baja del lente \(eye)"
        case .topOD, .topOI: return "Parte más alta del lente \(eye)"
        case .nasalOD, .nasalOI: return "Orilla nasal del lente \(eye)"
        case .temporalOD, .temporalOI: return "Orilla temporal del lente \(eye)"
        }
    }
    func hint(reflex: Bool) -> String {
        switch self {
        case .pupilOD, .pupilOI:
            return reflex ? "La cruz va en el reflejo de luz (el puntito blanco). El círculo debe coincidir con el iris."
                          : "La cruz va en el centro del iris. El círculo debe coincidir con su borde."
        case .bottomOD, .bottomOI: return "Alinea la línea con la orilla interior del aro, en su punto más bajo."
        case .topOD, .topOI: return "Alinea la línea con la orilla interior del aro, en su punto más alto."
        case .nasalOD, .nasalOI: return "Alinea la línea con la orilla interior del aro, del lado de la nariz."
        case .temporalOD, .temporalOI: return "Alinea la línea con la orilla interior del aro, del lado de la sien."
        }
    }
    var guide: GuideKind {
        switch self {
        case .pupilOD, .pupilOI: return .iris
        case .bottomOD, .bottomOI, .topOD, .topOI: return .horizontal
        default: return .vertical
        }
    }
    var color: UIColor {
        switch self {
        case .pupilOD, .pupilOI: return UIColor(hex: 0x3D7BFF)
        case .bottomOD, .bottomOI: return UIColor(hex: 0xFF5A5D)
        case .topOD, .topOI: return UIColor(hex: 0x2FD08A)
        default: return UIColor(hex: 0xF5B301)
        }
    }
}

/// Controla una medición: captura → revisión de puntos → resultado (y capturas adicionales).
final class MeasureFlow: ObservableObject {
    enum Stage { case capture, processing, review, result, failed(String) }

    @Published var stage: Stage = .capture
    let ctl = FaceCaptureController()
    let mode: CaptureMode
    let patientID: UUID
    let patientName: String
    let settings: AppSettings
    private var cfg: EngineConfig

    @Published private(set) var captures: [CaptureResult] = []
    @Published var reviewImage: CGImage?
    private(set) var mapping: DisplayMapping?
    @Published var points: [MarkStep: CGPoint] = [:]
    @Published var autoSteps: Set<MarkStep> = []
    @Published var moved: Set<MarkStep> = []
    @Published var confirmed: Set<MarkStep> = []
    @Published var current: MarkStep?
    private(set) var steps: [MarkStep] = []
    private var frameMetrics: FrameMetrics?
    @Published var result: MeasurementResult?
    @Published var savedTo: UUID?

    init(mode: CaptureMode, patientID: UUID, patientName: String, settings: AppSettings) {
        self.mode = mode
        self.patientID = patientID
        self.patientName = patientName
        self.settings = settings
        self.cfg = EngineConfig(settings)
        ctl.mode = mode
        ctl.configure(source: settings.cameraSource)
        ctl.onSamples = { [weak self] samples, blinks in self?.process(samples, blinks: blinks) }
    }

    // MARK: Captura

    private func process(_ samples: [FrameSample], blinks: Int) {
        stage = .processing
        let cfg = self.cfg, mode = self.mode
        DispatchQueue.global(qos: .userInitiated).async {
            let r = MeasurementEngine.aggregate(samples, cfg: cfg, mode: mode, droppedBlink: blinks)
            DispatchQueue.main.async { [weak self] in self?.handle(r) }
        }
    }

    private func handle(_ r: CaptureResult?) {
        guard let r = r else {
            stage = .failed("No se pudo medir: muy pocas fotos útiles. Revisa la luz, que el paciente no parpadee y repite.")
            return
        }
        captures.append(r)
        if captures.count == 1 && mode == .far {
            setupReview(r)
        } else {
            buildResult()
            stage = .result
        }
    }

    func captureAgain() {
        ctl.resetLive()
        stage = .capture
    }

    // MARK: Revisión

    private func disp(_ p: V2) -> CGPoint { mapping?.toDisplay(p + V2(0.5, 0.5)) ?? CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
    private func native(_ q: CGPoint) -> V2 { (mapping?.toNative(q) ?? V2(Float(q.x), Float(q.y))) - V2(0.5, 0.5) }

    private func setupReview(_ r: CaptureResult) {
        let s = r.bestSample
        guard let color = s.color else { buildResult(); stage = .result; return }
        let cam = s.camera
        let mid = (r.bestOD.apex + r.bestOI.apex) / 2
        let map = DisplayMapping.upright(nativeSize: CGSize(width: color.width, height: color.height),
                                         from: cam.project(mid), upTo: cam.project(mid + s.face.yAxis * 0.03))
        mapping = map
        reviewImage = ImageUtil.oriented(color, map.orientation) ?? color

        steps = [.pupilOD, .pupilOI, .bottomOD, .bottomOI]
        if settings.measureFrame { steps += [.nasalOD, .temporalOD, .topOD, .nasalOI, .temporalOI, .topOI] }

        points[.pupilOD] = disp(r.bestOD.pupilPx)
        points[.pupilOI] = disp(r.bestOI.pupilPx)
        if r.bestOD.method != .model { autoSteps.insert(.pupilOD) }
        if r.bestOI.method != .model { autoSteps.insert(.pupilOI) }
        let rims = MeasurementEngine.suggestRims(s, od: r.bestOD, oi: r.bestOI)
        let pairs: [(MarkStep, V2?)] = [(.bottomOD, rims.bottomOD), (.bottomOI, rims.bottomOI), (.topOD, rims.topOD), (.topOI, rims.topOI),
                                        (.nasalOD, rims.nasalOD), (.nasalOI, rims.nasalOI), (.temporalOD, rims.temporalOD), (.temporalOI, rims.temporalOI)]
        for (k, p) in pairs {
            if let p = p { points[k] = disp(p) }
            if rims.found.contains(k.rimKey) { autoSteps.insert(k) }
        }
        current = steps.first
        stage = .review
    }

    var pupilDisplayDistance: CGFloat {
        guard let a = points[.pupilOD], let b = points[.pupilOI] else { return 200 }
        return max(20, hypot(a.x - b.x, a.y - b.y))
    }
    var eyeAngle: CGFloat {
        guard let a = points[.pupilOD], let b = points[.pupilOI] else { return 0 }
        return atan2(b.y - a.y, b.x - a.x)
    }
    var irisDisplayRadius: CGFloat { CGFloat(captures.first?.bestOD.irisRadiusPx ?? 20) }

    var focusCenter: CGPoint {
        if let c = current, let p = points[c] { return p }
        guard let a = points[.pupilOD], let b = points[.pupilOI] else { return .zero }
        let d = pupilDisplayDistance
        let up = CGPoint(x: sin(eyeAngle), y: -cos(eyeAngle))
        return CGPoint(x: (a.x + b.x) / 2 - up.x * d * 0.05, y: (a.y + b.y) / 2 - up.y * d * 0.05)
    }
    var focusSpan: CGFloat {
        let d = pupilDisplayDistance
        guard let c = current else { return d * 2.6 }
        return c.isPupil ? d * 0.42 : d * 0.65
    }

    func updateCurrent(_ p: CGPoint) {
        guard let c = current else { return }
        points[c] = p
        moved.insert(c)
    }

    func confirmCurrent() {
        guard let c = current else { return }
        confirmed.insert(c)
        let i = steps.firstIndex(of: c) ?? 0
        current = steps.dropFirst(i + 1).first { !confirmed.contains($0) } ?? steps.first { !confirmed.contains($0) }
    }

    func back() {
        guard let c = current, let i = steps.firstIndex(of: c), i > 0 else { return }
        current = steps[i - 1]
    }

    func edit(_ step: MarkStep) { current = step }

    /// Puntos detectados automáticamente que aún no se han revisado ni movido.
    var detectedPending: Int {
        steps.filter { autoSteps.contains($0) && !moved.contains($0) && !confirmed.contains($0) }.count
    }

    func acceptDetected() {
        for s in steps where autoSteps.contains(s) && !moved.contains(s) { confirmed.insert(s) }
        current = steps.first { !confirmed.contains($0) }
        if current == nil { finishReview() }
    }

    var markerKeys: [MarkStep] { steps.filter { $0 != current && points[$0] != nil } }

    var markerSpecs: [MarkerSpec] {
        markerKeys.map { MarkerSpec(point: points[$0]!, color: $0.color, confirmed: confirmed.contains($0)) }
    }

    var lineSpecs: [LineSpec] {
        var out: [LineSpec] = []
        guard let a = points[.pupilOD], let b = points[.pupilOI] else { return out }
        out.append(LineSpec(a: a, b: b, color: UIColor(hex: 0x3D7BFF), dashed: false))
        let u = CGPoint(x: cos(eyeAngle), y: sin(eyeAngle)), n = CGPoint(x: -u.y, y: u.x)
        let w = pupilDisplayDistance * 0.16
        for (p, k) in [(a, MarkStep.bottomOD), (b, MarkStep.bottomOI)] {
            guard let q = points[k] else { continue }
            let h = (q.x - p.x) * n.x + (q.y - p.y) * n.y
            let foot = CGPoint(x: p.x + n.x * h, y: p.y + n.y * h)
            out.append(LineSpec(a: p, b: foot, color: UIColor(hex: 0xFF5A5D), dashed: true))
            out.append(LineSpec(a: CGPoint(x: foot.x - u.x * w, y: foot.y - u.y * w),
                                b: CGPoint(x: foot.x + u.x * w, y: foot.y + u.y * w), color: UIColor(hex: 0xFF5A5D), dashed: false))
        }
        return out
    }

    /// Aplica el pantoscópico medido con el nivel y recalcula alturas y vértice.
    func applyPanto(_ deg: Double) {
        cfg.measuredPanto = deg
        buildResult()
    }

    func finishReview() {
        buildResult()
        stage = .result
    }

    // MARK: Resultado

    func buildResult() {
        guard let first = captures.first else { return }
        var od = first.bestOD, oi = first.bestOI
        var dFar = 0.0, dOD = 0.0, dOI = 0.0
        var fm: FrameMetrics?

        if mode == .far && mapping != nil {
            let s = first.bestSample
            if moved.contains(.pupilOD), let q = points[.pupilOD] {
                od = MeasurementEngine.observe(s, right: true, cfg: cfg, override: native(q), radiusHint: first.bestOD.irisRadiusPx)
            }
            if moved.contains(.pupilOI), let q = points[.pupilOI] {
                oi = MeasurementEngine.observe(s, right: false, cfg: cfg, override: native(q), radiusHint: first.bestOI.irisRadiusPx)
            }
            let adj = MeasurementEngine.compose(s, od: od, oi: oi, cfg: cfg)
            let sc = cfg.pdScale * 1000
            dFar = Double(adj.farPD - first.bestMeasure.farPD) * sc
            dOD = Double(adj.monoOD - first.bestMeasure.monoOD) * sc
            dOI = Double(adj.monoOI - first.bestMeasure.monoOI) * sc
            var rims = RimPoints()
            func nat(_ k: MarkStep) -> V2? { steps.contains(k) ? points[k].map { native($0) } : nil }
            rims.bottomOD = nat(.bottomOD); rims.bottomOI = nat(.bottomOI)
            rims.topOD = nat(.topOD); rims.topOI = nat(.topOI)
            rims.nasalOD = nat(.nasalOD); rims.nasalOI = nat(.nasalOI)
            rims.temporalOD = nat(.temporalOD); rims.temporalOI = nat(.temporalOI)
            fm = MeasurementEngine.frameMetrics(s, od: od, oi: oi, rims: rims, cfg: cfg)
            frameMetrics = fm
        }

        var m = MeasurementResult()
        if let prev = result {
            m.id = prev.id
            m.reference = prev.reference
            m.imageFile = prev.imageFile
            m.date = prev.date
        }
        m.mode = mode
        let fars = captures.map { $0.farPD }
        let spreadAcross = captures.count > 1 ? (fars.max()! - fars.min()!) : first.spread
        let random = captures.count > 1 ? (fars.sd() ?? first.spread) / sqrt(Double(captures.count))
                                        : first.spread / sqrt(Double(max(1, first.framesUsed)))

        if mode == .far {
            let far = (fars.median() ?? first.farPD) + dFar
            let mOD = (captures.map { $0.monoOD }.median() ?? first.monoOD) + dOD
            let mOI = (captures.map { $0.monoOI }.median() ?? first.monoOI) + dOI
            m.farPD = far
            m.mono = EyePair(od: mOD, oi: mOI)
            m.pantoDeg = cfg.measuredPanto ?? cfg.pantoDeg
            m.pantoMeasured = cfg.measuredPanto != nil
            if let fm = fm {
                m.heights = EyePair(od: fm.heightOD, oi: fm.heightOI)
                m.vertex = EyePair(od: fm.vertexOD, oi: fm.vertexOI)
                m.vertexMeasured = fm.vertexMeasured
                m.pantoDeg = fm.pantoDeg
                m.pantoMeasured = fm.pantoMeasured
                if settings.measureFrame {
                    m.boxA = EyePair(od: fm.aOD, oi: fm.aOI)
                    m.boxB = EyePair(od: fm.bOD, oi: fm.bOI)
                    m.dbl = fm.dbl
                }
            }
            let vtx = [m.vertex.od, m.vertex.oi].compactMap { $0 }.mean() ?? cfg.vertexMM
            m.nearPD = MeasurementEngine.nearPD(monoOD: mOD, monoOI: mOI, readingMM: settings.readingCm * 10, crMM: cfg.crMM, vertexMM: vtx)
            m.nearDistanceCm = settings.readingCm
            m.uncertaintyPD = 2 * sqrt(random * random + pow(far * 0.004, 2) + 0.1 * 0.1)
        } else {
            let near = captures.map { $0.nearLens }.median() ?? first.nearLens
            m.nearPD = near
            m.nearDistanceCm = captures.map { $0.distanceCm }.median() ?? first.distanceCm
            m.uncertaintyPD = 2 * sqrt(random * random + pow(near * 0.004, 2) + 0.1 * 0.1)
        }
        m.distanceCm = captures.map { $0.distanceCm }.median() ?? first.distanceCm
        m.captures = captures.count
        m.framesUsed = captures.reduce(0) { $0 + $1.framesUsed }
        m.spreadPD = spreadAcross
        m.scaleUsed = cfg.pdScale
        m.centerRef = settings.centerRef.rawValue
        m.pantoSource = cfg.measuredPanto != nil ? "nivel" : (m.pantoMeasured ? "3D" : nil)

        var warns: [String] = []
        for c in captures { for w in c.warnings where !warns.contains(w) { warns.append(w) } }
        if captures.count >= 2 && spreadAcross > 0.5 {
            warns.insert(String(format: "Las capturas difieren %.1f mm. Toma otra para confirmar.", spreadAcross), at: 0)
        }
        if mode == .far, let fm = fm, !fm.vertexMeasured {
            warns.append(cfg.measuredPanto != nil
                         ? "No se pudo leer la profundidad del armazón; el vértice es un valor supuesto."
                         : "No se pudo leer la profundidad del armazón; vértice y pantoscópico son valores supuestos.")
        }
        if let h1 = m.heights.od, let h2 = m.heights.oi, abs(h1 - h2) > 2 {
            warns.append("Las alturas difieren más de 2 mm. Revisa que el armazón esté derecho.")
        }
        m.warnings = warns
        result = m
    }

    /// Foto con los puntos y la línea de alturas, para el expediente o para compartir.
    func annotatedImage() -> UIImage? {
        guard let img = reviewImage else { return nil }
        let size = CGSize(width: img.width, height: img.height)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIImage(cgImage: img).draw(in: CGRect(origin: .zero, size: size))
            let z = max(1, size.width / 700)
            for l in lineSpecs {
                let p = UIBezierPath(); p.move(to: l.a); p.addLine(to: l.b)
                p.lineWidth = 2 * z
                if l.dashed { p.setLineDash([5 * z, 4 * z], count: 2, phase: 0) }
                l.color.setStroke(); p.stroke()
            }
            for k in steps {
                guard let q = points[k] else { continue }
                let r = 9 * z
                let c = UIBezierPath(arcCenter: q, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true)
                c.lineWidth = 2 * z
                k.color.setStroke(); c.stroke()
            }
            _ = ctx
        }
    }
}
