import SwiftUI

struct ResultView: View {
    @ObservedObject var flow: MeasureFlow
    @EnvironmentObject var store: Store
    let onClose: () -> Void
    @State private var copied = false
    @State private var refFar = ""
    @State private var refOD = ""
    @State private var refOI = ""
    @State private var shareImage: UIImage?
    @State private var showLevel = false

    var body: some View {
        ScrollView {
            if let m = flow.result {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(flow.patientName).font(.system(size: 21, weight: .bold))
                            Text(m.date.formatted(date: .long, time: .shortened)).font(.footnote).foregroundColor(Theme.tinta3)
                        }
                        Spacer()
                        QualityBadge(m: m)
                    }

                    hero(m)

                    if m.mode == .far {
                        RxTable(m: m) { showLevel = true }
                        if m.boxA.od != nil || m.dbl != nil { FrameTable(m: m) }
                    }

                    if !m.warnings.isEmpty {
                        VStack(spacing: 8) { ForEach(m.warnings, id: \.self) { WarningRow(text: $0) } }
                    }

                    if m.captures < 3 {
                        Button { flow.captureAgain() } label: {
                            Label(m.captures == 1 ? "Medir otra vez (más precisión)" : "Agregar una tercera captura", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(PillButtonStyle(background: Theme.azul))
                    }

                    if m.mode == .far { validationCard }

                    HStack(spacing: 10) {
                        Button(copied ? "Copiado ✓" : "Copiar para la orden") {
                            UIPasteboard.general.string = m.orderText(patient: flow.patientName)
                            copied = true
                        }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                        if let img = shareImage {
                            ShareLink(item: Image(uiImage: img), preview: SharePreview("Medición de centrado", image: Image(uiImage: img))) {
                                Label("Compartir", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                        }
                    }

                    if flow.reviewImage != nil {
                        Button("Ajustar puntos") { flow.stage = .review; flow.current = nil }
                            .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta2))
                    }

                    Button(flow.savedTo == nil ? "Guardar en el expediente" : "Guardado ✓") { save() }
                        .buttonStyle(PillButtonStyle(background: Theme.rojo))
                        .disabled(flow.savedTo != nil)

                    Button("Cerrar", action: onClose)
                        .buttonStyle(PillButtonStyle(background: .clear, foreground: Theme.tinta3))
                }
                .padding(16)
            }
        }
        .background(Theme.fondo.ignoresSafeArea())
        .sheet(isPresented: $showLevel) {
            PantoLevelView { v in
                flow.applyPanto(v)
                shareImage = flow.annotatedImage()
                if let pid = flow.savedTo, let m = flow.result { store.update(m, in: pid) }
            }
        }
        .onAppear {
            if shareImage == nil { shareImage = flow.annotatedImage() }
            if let r = flow.result?.reference {
                refFar = r.farPD.map { fmt($0) } ?? ""
                refOD = r.monoOD.map { fmt($0) } ?? ""
                refOI = r.monoOI.map { fmt($0) } ?? ""
            }
        }
    }

    private func hero(_ m: MeasurementResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(m.mode == .far ? "DISTANCIA PUPILAR · LEJOS" : "DISTANCIA PUPILAR · CERCA")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.7)).tracking(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(fmt(m.mode == .far ? m.farPD : m.nearPD)).font(.system(size: 64, weight: .heavy)).monospacedDigit()
                Text("mm").font(.system(size: 20, weight: .semibold)).foregroundColor(Theme.azulClaro)
            }
            .foregroundColor(.white)
            if m.mode == .far {
                Text("Redondeo \(round05(m.farPD)) · DP cerca \(fmt(m.nearPD)) mm a \(Int(m.nearDistanceCm ?? 40)) cm")
                    .font(.subheadline).foregroundColor(.white.opacity(0.8))
            } else {
                Text("A \(fmt(m.nearDistanceCm, 0)) cm de lectura, en el plano del lente")
                    .font(.subheadline).foregroundColor(.white.opacity(0.8))
            }
            Text("Margen estimado ± \(fmt(m.uncertaintyPD)) mm · \(m.captures) captura\(m.captures == 1 ? "" : "s") · \(m.framesUsed) fotos")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                .padding(.vertical, 5).padding(.horizontal, 11).background(Color.white.opacity(0.12)).clipShape(Capsule())
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                LinearGradient(colors: [Theme.marino3, Theme.marino], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.azulLuz.opacity(0.38), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var validationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Validación (opcional)").font(.system(size: 15, weight: .semibold))
            Text("Escribe lo que marcó el pupilómetro para este paciente. Sirve para medir la precisión real de la app.")
                .font(.footnote).foregroundColor(Theme.tinta3)
            HStack(spacing: 8) {
                RefField(label: "DP lejos", text: $refFar)
                RefField(label: "Mono OD", text: $refOD)
                RefField(label: "Mono OI", text: $refOI)
            }
        }
        .card()
        .onChange(of: refFar) { _ in applyRef() }
        .onChange(of: refOD) { _ in applyRef() }
        .onChange(of: refOI) { _ in applyRef() }
    }

    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    private func applyRef() {
        guard var m = flow.result else { return }
        m.reference = PupilometerReference(farPD: num(refFar), monoOD: num(refOD), monoOI: num(refOI))
        flow.result = m
        if let pid = flow.savedTo { store.update(m, in: pid) }
    }

    private func save() {
        guard var m = flow.result else { return }
        if m.imageFile == nil, let img = shareImage ?? flow.annotatedImage() { m.imageFile = store.saveImage(img) }
        flow.result = m
        store.add(m, to: flow.patientID)
        flow.savedTo = flow.patientID
    }
}

struct RefField: View {
    let label: String
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundColor(Theme.tinta3)
            TextField("—", text: $text)
                .keyboardType(.decimalPad)
                .padding(10).background(Theme.niebla).clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct QualityBadge: View {
    let m: MeasurementResult
    var body: some View {
        let ok = m.warnings.isEmpty && m.uncertaintyPD <= 0.6
        Text(ok ? "Medición confiable" : (m.warnings.isEmpty ? "Margen amplio" : "Revisa \(m.warnings.count) aviso\(m.warnings.count == 1 ? "" : "s")"))
            .font(.system(size: 13, weight: .bold))
            .padding(.vertical, 6).padding(.horizontal, 12)
            .background((ok ? Theme.ok : Theme.ambar).opacity(0.1))
            .foregroundColor(ok ? Theme.ok : Theme.ambar)
            .clipShape(Capsule())
    }
}

struct RxTable: View {
    let m: MeasurementResult
    var onMeasurePanto: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("").frame(maxWidth: .infinity, alignment: .leading)
                Text("OD").frame(width: 90)
                Text("OI").frame(width: 90)
            }
            .font(.system(size: 13, weight: .bold)).foregroundColor(Theme.azul)
            .padding(.vertical, 8)
            row("DP mono", m.mono.od, m.mono.oi)
            Divider()
            row("Altura", m.heights.od, m.heights.oi)
            Divider()
            row("Vértice" + (m.vertexMeasured ? "" : "*"), m.vertex.od, m.vertex.oi)
            if let p = m.pantoDeg {
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pantoscópico" + (m.pantoMeasured ? "" : "*")).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.tinta2)
                        Text(m.pantoSource == "nivel" ? "medido con el nivel" : (m.pantoSource == "3D" ? "estimado en 3D" : "valor supuesto"))
                            .font(.caption).foregroundColor(m.pantoSource == "nivel" ? Theme.ok : Theme.tinta3)
                    }
                    Spacer()
                    Text("\(fmt(p, m.pantoSource == "nivel" ? 1 : 0))°").font(.system(size: 20, weight: .bold)).monospacedDigit()
                }
                .padding(.vertical, 10)
                if let action = onMeasurePanto {
                    Button(action: action) {
                        Label(m.pantoSource == "nivel" ? "Medir otra vez con el nivel" : "Medir con el nivel del celular (más preciso)",
                              systemImage: "level")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.azul.opacity(0.08))
                            .foregroundColor(Theme.azul)
                            .clipShape(Capsule())
                    }
                    .padding(.bottom, 6)
                }
            }
            if !m.vertexMeasured || !m.pantoMeasured {
                Text("* valor supuesto (no se pudo medir con profundidad)").font(.caption).foregroundColor(Theme.tinta3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
        }
        .card()
    }

    private func row(_ label: String, _ a: Double?, _ b: Double?) -> some View {
        HStack {
            Text(label).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.tinta2)
                .frame(maxWidth: .infinity, alignment: .leading)
            cell(a).frame(width: 90)
            cell(b).frame(width: 90)
        }
        .padding(.vertical, 10)
    }

    private func cell(_ v: Double?) -> some View {
        VStack(spacing: 0) {
            Text(fmt(v)).font(.system(size: 22, weight: .bold)).monospacedDigit()
            Text(v == nil ? "" : "≈ \(round05(v))").font(.caption).foregroundColor(Theme.tinta3)
        }
    }
}

struct FrameTable: View {
    let m: MeasurementResult
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Armazón (boxing)").font(.system(size: 15, weight: .semibold))
            HStack {
                stat("A", m.boxA.od, m.boxA.oi)
                stat("B", m.boxB.od, m.boxB.oi)
                VStack(spacing: 2) {
                    Text("DBL").font(.caption).foregroundColor(Theme.tinta3)
                    Text(fmt(m.dbl)).font(.system(size: 20, weight: .bold)).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .card()
    }
    private func stat(_ k: String, _ a: Double?, _ b: Double?) -> some View {
        VStack(spacing: 2) {
            Text(k).font(.caption).foregroundColor(Theme.tinta3)
            Text(fmt(a ?? b)).font(.system(size: 20, weight: .bold)).monospacedDigit()
            if let a = a, let b = b { Text("OD \(fmt(a)) · OI \(fmt(b))").font(.caption2).foregroundColor(Theme.tinta3) }
        }
        .frame(maxWidth: .infinity)
    }
}
