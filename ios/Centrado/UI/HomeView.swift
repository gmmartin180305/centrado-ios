import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: AppSettings
    @State private var showNew = false
    @State private var showSettings = false
    @State private var flow: MeasureFlow?
    @State private var showLevel = false
    @State private var levelValue: Double?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        HStack(spacing: 9) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [Theme.azulLuz, Theme.azul], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().fill(Color.white).frame(width: 10, height: 10))
                            Text("Centrado").font(.system(size: 18, weight: .bold)).foregroundColor(Theme.tinta)
                        }
                        Spacer()
                        Button { showSettings = true } label: {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold))
                                .frame(width: 40, height: 40).background(Theme.niebla).clipShape(Circle())
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mide DP y alturas").foregroundColor(Theme.tinta)
                        Text("con profundidad real.").foregroundColor(Theme.azul)
                    }
                    .font(.system(size: 36, weight: .heavy))
                    .tracking(-1)

                    if !FaceCaptureController.anySupported {
                        WarningRow(text: "Este dispositivo no tiene cámara TrueDepth (Face ID) ni LiDAR. La app necesita un iPhone o iPad con Face ID.")
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Sin tarjeta ni cinta: la cámara de Face ID mide la distancia sola.", systemImage: "faceid")
                        Label("Ráfaga de 16 fotos con profundidad; se descartan las malas.", systemImage: "square.stack.3d.up")
                        Label("Cámara frontal o trasera: voltéala durante la captura.", systemImage: "arrow.triangle.2.circlepath.camera")
                        Label("Reflejo corneal, como un pupilómetro.", systemImage: "sun.max")
                    }
                    .font(.system(size: 15))
                    .foregroundColor(Theme.tinta2)
                    .card()

                    Button { showNew = true } label: {
                        Label("Nueva medición", systemImage: "camera.fill")
                    }
                    .buttonStyle(PillButtonStyle(background: Theme.rojo))
                    .disabled(!FaceCaptureController.anySupported)

                    Button { showLevel = true } label: {
                        HStack {
                            Image(systemName: "level").foregroundColor(Theme.azul)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Nivel pantoscópico").font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.tinta)
                                Text(levelValue.map { "Última lectura: \(fmt($0))°" } ?? "Apoya el celular en el lente · ±0.5°")
                                    .font(.footnote).foregroundColor(Theme.tinta3)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(Theme.tinta3)
                        }
                        .card()
                    }

                    NavigationLink {
                        ValidationView()
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.seal").foregroundColor(Theme.azul)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Validación contra pupilómetro").font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.tinta)
                                Text("\(store.validationPairs.count) mediciones comparadas").font(.footnote).foregroundColor(Theme.tinta3)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundColor(Theme.tinta3)
                        }
                        .card()
                    }

                    if !store.patients.isEmpty {
                        Text("Pacientes").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.tinta2).padding(.top, 6)
                        VStack(spacing: 0) {
                            ForEach(store.sortedPatients.prefix(30)) { p in
                                NavigationLink { PatientDetailView(patientID: p.id) } label: { PatientRow(patient: p) }
                                if p.id != store.sortedPatients.prefix(30).last?.id { Divider().padding(.leading, 16) }
                            }
                        }
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.linea))
                    }
                }
                .padding(16)
            }
            .background(Theme.fondo.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .sheet(isPresented: $showNew) {
            NewMeasurementSheet { name, mode in
                let id = store.findOrCreate(name: name)
                showNew = false
                let display = store.patient(id)?.name ?? name
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    flow = MeasureFlow(mode: mode, patientID: id, patientName: display, settings: settings)
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showLevel) { PantoLevelView { levelValue = $0 } }
        .fullScreenCover(item: $flow) { f in
            MeasureFlowView(flow: f) { flow = nil }
        }
    }
}

extension MeasureFlow: Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}

struct PatientRow: View {
    let patient: Patient
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(patient.name).font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.tinta).lineLimit(1)
                Text(patient.measurements.last.map { $0.date.formatted(date: .abbreviated, time: .shortened) } ?? "Sin mediciones")
                    .font(.footnote).foregroundColor(Theme.tinta3)
            }
            Spacer()
            if let m = patient.measurements.last, let pd = m.farPD ?? m.nearPD {
                Text("\(fmt(pd)) mm").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundColor(Theme.azul)
            }
            Image(systemName: "chevron.right").font(.footnote).foregroundColor(Theme.tinta3)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct NewMeasurementSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: AppSettings
    @State private var name = ""
    @State private var mode: CaptureMode = .far
    let onStart: (String, CaptureMode) -> Void

    var suggestions: [Patient] {
        let q = name.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return store.patients.filter { $0.name.localizedCaseInsensitiveContains(q) && $0.name.caseInsensitiveCompare(q) != .orderedSame }.prefix(4).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Nueva medición").font(.system(size: 22, weight: .bold)).padding(.top, 20)
            VStack(alignment: .leading, spacing: 6) {
                Text("Paciente").font(.system(size: 14, weight: .semibold))
                TextField("Nombre o folio", text: $name)
                    .padding(14).background(Theme.niebla).clipShape(RoundedRectangle(cornerRadius: 14))
                ForEach(suggestions) { p in
                    Button { name = p.name } label: {
                        Label(p.name, systemImage: "person.crop.circle").font(.subheadline)
                    }
                }
            }
            Picker("Tipo", selection: $mode) {
                Text("Lejos y alturas").tag(CaptureMode.far)
                Text("Cerca (lectura)").tag(CaptureMode.near)
            }
            .pickerStyle(.segmented)
            if FaceCaptureController.isSupported && FaceCaptureController.rearSupported {
                Picker("Cámara", selection: $settings.cameraSource) {
                    ForEach(CaptureSource.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(settings.cameraSource == .rear
                     ? "Tú sostienes el celular y ves la pantalla. El paciente mira la lente trasera."
                     : "La pantalla mira al paciente; la guía por voz te dice cuándo está listo.")
                    .font(.footnote).foregroundColor(Theme.tinta3)
            }
            if mode == .far {
                Toggle("Medir también el armazón (A, B, DBL)", isOn: $settings.measureFrame)
                    .font(.system(size: 15))
                Text("Ten el armazón puesto. El paciente mira a la cámara con el celular a la altura de sus ojos, a unos 40 cm.")
                    .font(.footnote).foregroundColor(Theme.tinta3)
            } else {
                Text("El paciente sostiene el celular como para leer y mira la cámara. Se mide la DP de cerca a su distancia real de lectura.")
                    .font(.footnote).foregroundColor(Theme.tinta3)
            }
            Spacer()
            Button("Empezar") { onStart(name, mode) }
                .buttonStyle(PillButtonStyle(background: Theme.rojo))
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }
}

struct MeasureFlowView: View {
    @ObservedObject var flow: MeasureFlow
    let onClose: () -> Void

    var body: some View {
        switch flow.stage {
        case .capture, .processing:
            CaptureView(ctl: flow.ctl, onCancel: onClose)
        case .review:
            ReviewView(flow: flow, onExit: onClose)
        case .result:
            ResultView(flow: flow, onClose: onClose)
        case .failed(let msg):
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundColor(Color(hex: 0xF5A524))
                Text(msg).multilineTextAlignment(.center).foregroundColor(Theme.tinta2)
                Spacer()
                Button("Intentar otra vez") { flow.captureAgain() }.buttonStyle(PillButtonStyle(background: Theme.azul))
                Button("Salir", action: onClose).buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta2))
            }
            .padding(24)
            .background(Theme.fondo.ignoresSafeArea())
        }
    }
}
