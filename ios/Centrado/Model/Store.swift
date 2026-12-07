import Foundation
import UIKit

/// Expediente local: pacientes y mediciones en un JSON, fotos como JPEG en Documentos.
final class Store: ObservableObject {
    @Published private(set) var patients: [Patient] = []

    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private let url = Store.docs.appendingPathComponent("pacientes.json")

    init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Patient].self, from: data) else { return }
        patients = list
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(patients) else { return }
        try? data.write(to: url, options: .atomic)
    }

    var sortedPatients: [Patient] {
        patients.sorted { ($0.measurements.last?.date ?? $0.created) > ($1.measurements.last?.date ?? $1.created) }
    }

    func patient(_ id: UUID) -> Patient? { patients.first { $0.id == id } }

    @discardableResult
    func findOrCreate(name: String) -> UUID {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = clean.isEmpty ? "Sin nombre" : clean
        if !clean.isEmpty, let p = patients.first(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            return p.id
        }
        let p = Patient(name: finalName)
        patients.append(p)
        save()
        return p.id
    }

    func add(_ m: MeasurementResult, to id: UUID) {
        guard let i = patients.firstIndex(where: { $0.id == id }) else { return }
        patients[i].measurements.append(m)
        save()
    }

    func update(_ m: MeasurementResult, in id: UUID) {
        guard let i = patients.firstIndex(where: { $0.id == id }),
              let j = patients[i].measurements.firstIndex(where: { $0.id == m.id }) else { return }
        patients[i].measurements[j] = m
        save()
    }

    func updatePatient(_ p: Patient) {
        guard let i = patients.firstIndex(where: { $0.id == p.id }) else { return }
        patients[i] = p
        save()
    }

    func deleteMeasurement(_ mid: UUID, from id: UUID) {
        guard let i = patients.firstIndex(where: { $0.id == id }) else { return }
        if let m = patients[i].measurements.first(where: { $0.id == mid }), let f = m.imageFile {
            try? FileManager.default.removeItem(at: Store.imageURL(f))
        }
        patients[i].measurements.removeAll { $0.id == mid }
        save()
    }

    func deletePatient(_ id: UUID) {
        if let p = patient(id) {
            for m in p.measurements { if let f = m.imageFile { try? FileManager.default.removeItem(at: Store.imageURL(f)) } }
        }
        patients.removeAll { $0.id == id }
        save()
    }

    static func imageURL(_ name: String) -> URL { docs.appendingPathComponent(name) }

    func saveImage(_ img: UIImage) -> String? {
        guard let data = img.jpegData(compressionQuality: 0.9) else { return nil }
        let name = "foto-\(UUID().uuidString).jpg"
        do { try data.write(to: Store.imageURL(name)); return name } catch { return nil }
    }

    /// Todas las mediciones con referencia de pupilómetro (para validación).
    var validationPairs: [(patient: String, m: MeasurementResult)] {
        patients.flatMap { p in p.measurements.filter { $0.reference.farPD != nil && $0.farPD != nil }.map { (patient: p.name, m: $0) } }
    }
}
