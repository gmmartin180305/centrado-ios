import Foundation
import Combine

enum CenterReference: String, CaseIterable, Identifiable {
    case reflex = "reflejo"
    case limbus = "iris"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .reflex: return "Reflejo corneal (como pupilómetro)"
        case .limbus: return "Centro del iris"
        }
    }
}

enum CameraSide: String, CaseIterable, Identifiable {
    case top, left, right
    var id: String { rawValue }
    var label: String {
        switch self {
        case .top: return "Arriba"
        case .left: return "Izquierda"
        case .right: return "Derecha"
        }
    }
}

enum CaptureSource: String, CaseIterable, Identifiable {
    case front, rear
    var id: String { rawValue }
    var label: String {
        switch self {
        case .front: return "Frontal (Face ID)"
        case .rear: return "Trasera (LiDAR)"
        }
    }
}

final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var crMM: Double { didSet { d.set(crMM, forKey: "crMM") } }
    @Published var vertexMM: Double { didSet { d.set(vertexMM, forKey: "vertexMM") } }
    @Published var pantoDeg: Double { didSet { d.set(pantoDeg, forKey: "pantoDeg") } }
    @Published var readingCm: Double { didSet { d.set(readingCm, forKey: "readingCm") } }
    @Published var autoCapture: Bool { didSet { d.set(autoCapture, forKey: "autoCapture") } }
    @Published var framesPerCapture: Int { didSet { d.set(framesPerCapture, forKey: "framesPerCapture") } }
    @Published var pdScale: Double { didSet { d.set(pdScale, forKey: "pdScale") } }
    @Published var measureFrame: Bool { didSet { d.set(measureFrame, forKey: "measureFrame") } }
    @Published var centerRef: CenterReference { didSet { d.set(centerRef.rawValue, forKey: "centerRef") } }
    @Published var cameraSide: CameraSide { didSet { d.set(cameraSide.rawValue, forKey: "cameraSide") } }
    @Published var voiceGuide: Bool { didSet { d.set(voiceGuide, forKey: "voiceGuide") } }
    @Published var cameraSource: CaptureSource { didSet { d.set(cameraSource.rawValue, forKey: "cameraSource") } }
    @Published var rearLight: Bool { didSet { d.set(rearLight, forKey: "rearLight") } }
    @Published var levelOffset: Double { didSet { d.set(levelOffset, forKey: "levelOffset") } }

    init() {
        crMM = d.object(forKey: "crMM") as? Double ?? 13.5
        vertexMM = d.object(forKey: "vertexMM") as? Double ?? 12
        pantoDeg = d.object(forKey: "pantoDeg") as? Double ?? 8
        readingCm = d.object(forKey: "readingCm") as? Double ?? 40
        autoCapture = d.object(forKey: "autoCapture") as? Bool ?? true
        framesPerCapture = d.object(forKey: "framesPerCapture") as? Int ?? 16
        pdScale = d.object(forKey: "pdScale") as? Double ?? 1
        measureFrame = d.object(forKey: "measureFrame") as? Bool ?? false
        centerRef = CenterReference(rawValue: d.string(forKey: "centerRef") ?? "") ?? .reflex
        cameraSide = CameraSide(rawValue: d.string(forKey: "cameraSide") ?? "") ?? .top
        voiceGuide = d.object(forKey: "voiceGuide") as? Bool ?? true
        cameraSource = CaptureSource(rawValue: d.string(forKey: "cameraSource") ?? "") ?? .front
        rearLight = d.object(forKey: "rearLight") as? Bool ?? true
        levelOffset = d.object(forKey: "levelOffset") as? Double ?? 0
    }
}
