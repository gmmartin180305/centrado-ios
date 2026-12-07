import SwiftUI

struct PatientDetailView: View {
    @EnvironmentObject var store: Store
    let patientID: UUID
    @State private var notes = ""
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let p = store.patient(patientID) {
            List {
                Section("Notas") {
                    TextField("Graduación, armazón, observaciones…", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                        .onChange(of: notes) { v in
                            var q = p; q.notes = v; store.updatePatient(q)
                        }
                }
                Section("Mediciones") {
                    if p.measurements.isEmpty { Text("Sin mediciones").foregroundColor(Theme.tinta3) }
                    ForEach(p.measurements.reversed()) { m in
                        NavigationLink { MeasurementDetailView(patientID: p.id, measurementID: m.id) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundColor(Theme.tinta3)
                                Text(m.mode == .far
                                     ? "DP \(fmt(m.farPD)) · OD \(fmt(m.mono.od)) / OI \(fmt(m.mono.oi)) · Alt \(fmt(m.heights.od)) / \(fmt(m.heights.oi))"
                                     : "DP cerca \(fmt(m.nearPD)) a \(fmt(m.nearDistanceCm, 0)) cm")
                                    .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            }
                        }
                    }
                    .onDelete { idx in
                        let list = Array(p.measurements.reversed())
                        for i in idx { store.deleteMeasurement(list[i].id, from: p.id) }
                    }
                }
                if p.measurements.count >= 2 { Section("Comparación") { history(p) } }
                Section {
                    Button("Borrar paciente", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(p.name)
            .onAppear { notes = p.notes }
            .confirmationDialog("¿Borrar a \(p.name) y todas sus mediciones? No se puede deshacer.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { store.deletePatient(p.id); dismiss() }
            }
        } else {
            Text("Paciente no encontrado")
        }
    }

    private func history(_ p: Patient) -> some View {
        let fars = p.measurements.compactMap { $0.farPD }
        return VStack(alignment: .leading, spacing: 4) {
            if let mn = fars.min(), let mx = fars.max() {
                Text("DP lejos entre \(fmt(mn)) y \(fmt(mx)) mm (\(fars.count) mediciones)")
                Text("Diferencia máxima: \(fmt(mx - mn)) mm").foregroundColor(mx - mn > 1 ? Theme.ambar : Theme.ok)
            }
        }
        .font(.subheadline)
    }
}

struct MeasurementDetailView: View {
    @EnvironmentObject var store: Store
    let patientID: UUID
    let measurementID: UUID
    @State private var refFar = ""
    @State private var refOD = ""
    @State private var refOI = ""

    var m: MeasurementResult? { store.patient(patientID)?.measurements.first { $0.id == measurementID } }

    var body: some View {
        ScrollView {
            if let m = m {
                VStack(alignment: .leading, spacing: 14) {
                    if let f = m.imageFile, let img = UIImage(contentsOfFile: Store.imageURL(f).path) {
                        Image(uiImage: img).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    Text(m.orderText(patient: store.patient(patientID)?.name))
                        .font(.system(size: 15, design: .monospaced)).card()
                    if m.mode == .far { RxTable(m: m) }
                    ForEach(m.warnings, id: \.self) { WarningRow(text: $0) }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Pupilómetro (validación)").font(.system(size: 15, weight: .semibold))
                        HStack(spacing: 8) {
                            RefField(label: "DP lejos", text: $refFar)
                            RefField(label: "Mono OD", text: $refOD)
                            RefField(label: "Mono OI", text: $refOI)
                        }
                        Button("Guardar referencia") { saveRef(m) }.buttonStyle(PillButtonStyle(background: Theme.azul))
                    }
                    .card()
                    HStack {
                        Button {
                            UIPasteboard.general.string = m.orderText(patient: store.patient(patientID)?.name)
                        } label: { Label("Copiar", systemImage: "doc.on.doc") }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                        ShareLink(item: m.orderText(patient: store.patient(patientID)?.name)) {
                            Label("Compartir", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                    }
                }
                .padding(16)
                .onAppear {
                    refFar = m.reference.farPD.map { fmt($0) } ?? ""
                    refOD = m.reference.monoOD.map { fmt($0) } ?? ""
                    refOI = m.reference.monoOI.map { fmt($0) } ?? ""
                }
            }
        }
        .background(Theme.fondo.ignoresSafeArea())
        .navigationTitle("Medición")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
    private func saveRef(_ m: MeasurementResult) {
        var q = m
        q.reference = PupilometerReference(farPD: num(refFar), monoOD: num(refOD), monoOI: num(refOI))
        store.update(q, in: patientID)
    }
}
