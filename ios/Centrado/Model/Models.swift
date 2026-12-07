import Foundation

enum CaptureMode: String, Codable {
    case far, near
}

struct EyePair: Codable, Hashable {
    var od: Double?
    var oi: Double?
}

struct PupilometerReference: Codable, Hashable {
    var farPD: Double?
    var monoOD: Double?
    var monoOI: Double?
}

struct MeasurementResult: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var mode: CaptureMode = .far
    var farPD: Double?
    var mono = EyePair()
    var nearPD: Double?
    var nearDistanceCm: Double?
    var heights = EyePair()
    var vertex = EyePair()
    var vertexMeasured = false
    var pantoDeg: Double?
    var pantoMeasured = false
    var pantoSource: String?       // "nivel", "3D" o nil (supuesto)
    var boxA = EyePair()
    var boxB = EyePair()
    var dbl: Double?
    var distanceCm: Double = 0
    var captures: Int = 1
    var framesUsed: Int = 0
    var spreadPD: Double = 0
    var uncertaintyPD: Double = 0
    var scaleUsed: Double = 1
    var centerRef: String = "reflejo"
    var warnings: [String] = []
    var imageFile: String?
    var reference = PupilometerReference()
}

struct Patient: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var notes: String = ""
    var created = Date()
    var measurements: [MeasurementResult] = []
}

extension MeasurementResult {
    func orderText(patient: String?) -> String {
        func f(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "—" }
        var lines: [String] = []
        let df = DateFormatter()
        df.locale = Locale(identifier: "es_MX")
        df.dateStyle = .medium
        df.timeStyle = .short
        lines.append([patient, df.string(from: date)].compactMap { $0 }.joined(separator: " · "))
        if mode == .far {
            lines.append("DP lejos: \(f(farPD)) mm")
            lines.append("DP mono: OD \(f(mono.od)) / OI \(f(mono.oi)) mm")
            if heights.od != nil || heights.oi != nil { lines.append("Altura: OD \(f(heights.od)) / OI \(f(heights.oi)) mm") }
            if let n = nearPD { lines.append("DP cerca (\(Int((nearDistanceCm ?? 40).rounded())) cm): \(f(n)) mm") }
            if vertex.od != nil { lines.append("Vértice: OD \(f(vertex.od)) / OI \(f(vertex.oi)) mm\(vertexMeasured ? "" : " (supuesto)")") }
            if let p = pantoDeg {
                let src = pantoSource == "nivel" ? " (nivel)" : (pantoMeasured ? "" : " (supuesto)")
                lines.append("Pantoscópico: \(String(format: pantoSource == "nivel" ? "%.1f" : "%.0f", p))°\(src)")
            }
            if boxA.od != nil || dbl != nil {
                lines.append("Armazón: A \(f(boxA.od ?? boxA.oi)) · B \(f(boxB.od ?? boxB.oi)) · DBL \(f(dbl)) mm")
            }
        } else {
            lines.append("DP cerca a \(Int((nearDistanceCm ?? 0).rounded())) cm: \(f(nearPD)) mm")
        }
        return lines.joined(separator: "\n")
    }
}
