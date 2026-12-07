import SwiftUI
import UIKit

/// Ángulo pantoscópico con el inclinómetro del celular (precisión típica ±0.5°).
/// Se mide en uno o dos lentes y se usa el promedio.
struct PantoLevelView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var meter = TiltMeter()
    var initialEye = "OD"
    var onDone: ((Double) -> Void)?

    @State private var readings: [String: Double] = [:]
    @State private var eye = "OD"
    @State private var showCalib = false
    @State private var calibrated = false

    private var average: Double? {
        let v = Array(readings.values)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    steps

                    gauge

                    Picker("Lente", selection: $eye) {
                        Text("Lente OD" + (readings["OD"] != nil ? " ✓" : "")).tag("OD")
                        Text("Lente OI" + (readings["OI"] != nil ? " ✓" : "")).tag("OI")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: eye) { _ in meter.reset() }

                    if !readings.isEmpty { summary }

                    if meter.reading != nil {
                        Button("Medir otra vez") { meter.reset() }
                            .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                    }

                    if let avg = average {
                        Button("Usar \(fmt(avg))°") {
                            onDone?(avg)
                            dismiss()
                        }
                        .buttonStyle(PillButtonStyle(background: Theme.rojo))
                    }

                    calibration
                }
                .padding(16)
            }
            .background(Theme.fondo.ignoresSafeArea())
            .navigationTitle("Ángulo pantoscópico")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } }
        }
        .onAppear {
            eye = initialEye
            meter.offset = settings.levelOffset
            meter.onLock = { v in
                readings[eye] = v
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if settings.voiceGuide {
                    let other = eye == "OD" ? "OI" : "OD"
                    let next = readings[other] == nil ? " Ahora puedes medir el lente \(other == "OD" ? "derecho" : "izquierdo")." : ""
                    let n = String(format: "%.1f", v).replacingOccurrences(of: ".", with: " punto ")
                    Voice.shared.say("Listo. \(n) grados." + next, force: true)
                }
            }
            meter.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            meter.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: Partes

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepRow(1, "person.fill", "Armazón ajustado. El paciente mira al frente, a un punto lejano a la altura de sus ojos, con la cabeza natural (sin subir ni bajar la barbilla).")
            stepRow(2, "iphone.gen3", "Apoya la parte trasera del celular sobre el lente \(eye), tocando el aro arriba y abajo. Usa la mitad de abajo del celular, lejos del bloque de cámaras.")
            stepRow(3, "hand.raised.fill", "No presiones el armazón ni muevas la cabeza del paciente. Quédate quieto: se mide solo en un par de segundos.")
        }
        .card()
    }

    private func stepRow(_ n: Int, _ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Theme.azul.opacity(0.1)).frame(width: 34, height: 34)
                Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.azul)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Paso \(n)").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.azul)
                Text(text).font(.system(size: 14)).foregroundColor(Theme.tinta2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var gauge: some View {
        let shown = meter.reading ?? meter.angle
        let locked = meter.reading != nil
        return VStack(spacing: 12) {
            ZStack {
                ProfileSketch(angle: shown)
                    .frame(width: 150, height: 170)
                Circle()
                    .trim(from: 0, to: locked ? 1 : meter.steady)
                    .stroke(locked ? Color(hex: 0x2FD08A) : Theme.azulLuz, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 200, height: 200)
            }
            .frame(height: 210)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(fmt(shown)).font(.system(size: 60, weight: .heavy)).monospacedDigit()
                Text("°").font(.system(size: 30, weight: .bold)).foregroundColor(Theme.azulClaro)
            }
            .foregroundColor(.white)

            Text(statusText)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(locked ? Color(hex: 0x2FD08A) : .white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [Theme.marino3, Theme.marino], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var statusText: String {
        if !meter.available { return "Este dispositivo no tiene sensor de movimiento." }
        if meter.reading != nil { return "Lente \(eye) fijado" }
        if !meter.upright { return "Pon el celular vertical, apoyado en el lente" }
        if meter.steady > 0 { return "Quieto… midiendo" }
        return "Apoya el celular y quédate quieto"
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                cell("OD", readings["OD"])
                cell("OI", readings["OI"])
                cell("Promedio", average)
            }
            if let a = readings["OD"], let b = readings["OI"], abs(a - b) > 2 {
                WarningRow(text: String(format: "Los dos lentes difieren %.1f°. Revisa que el armazón esté derecho y bien ajustado.", abs(a - b)))
            }
        }
        .card()
    }

    private func cell(_ k: String, _ v: Double?) -> some View {
        VStack(spacing: 2) {
            Text(k).font(.caption).foregroundColor(Theme.tinta3)
            Text(v.map { fmt($0) + "°" } ?? "—").font(.system(size: 22, weight: .bold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation { showCalib.toggle() }
            } label: {
                HStack {
                    Image(systemName: "level")
                    Text("Calibrar el nivel")
                    Spacer()
                    Text(settings.levelOffset == 0 ? "sin calibrar" : String(format: "ajuste %.1f°", settings.levelOffset))
                        .foregroundColor(Theme.tinta3)
                    Image(systemName: showCalib ? "chevron.up" : "chevron.down").foregroundColor(Theme.tinta3)
                }
                .font(.system(size: 15, weight: .semibold))
            }
            if showCalib {
                Text("Una sola vez: apoya la parte trasera del celular contra el marco de una puerta o una pared bien vertical y toca Calibrar. Si usas funda, calibra con la funda puesta.")
                    .font(.footnote).foregroundColor(Theme.tinta3)
                HStack(spacing: 10) {
                    Button(calibrated ? "Calibrado ✓" : "Calibrar ahora") {
                        settings.levelOffset = meter.rawNow
                        meter.offset = settings.levelOffset
                        meter.reset()
                        calibrated = true
                    }
                    .buttonStyle(PillButtonStyle(background: Theme.azul))
                    .disabled(!meter.upright)
                    if settings.levelOffset != 0 {
                        Button("Quitar") {
                            settings.levelOffset = 0
                            meter.offset = 0
                            meter.reset()
                        }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta2))
                        .frame(maxWidth: 110)
                    }
                }
            }
        }
        .card()
    }
}

/// Dibujo de perfil: la línea vertical de referencia y el armazón inclinado al ángulo actual.
struct ProfileSketch: View {
    let angle: Double

    var body: some View {
        ZStack {
            // Vertical de referencia
            Path { p in
                p.move(to: CGPoint(x: 75, y: 5))
                p.addLine(to: CGPoint(x: 75, y: 165))
            }
            .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))

            // Perfil sencillo de la cara (frente, nariz, mejilla)
            Path { p in
                p.move(to: CGPoint(x: 120, y: 10))
                p.addQuadCurve(to: CGPoint(x: 112, y: 70), control: CGPoint(x: 108, y: 40))
                p.addLine(to: CGPoint(x: 92, y: 100))
                p.addLine(to: CGPoint(x: 110, y: 108))
                p.addQuadCurve(to: CGPoint(x: 118, y: 160), control: CGPoint(x: 112, y: 135))
            }
            .stroke(Color.white.opacity(0.25), lineWidth: 2)

            // Armazón / celular inclinado
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.azulLuz)
                .frame(width: 6, height: 120)
                .rotationEffect(.degrees(-angle))
                .position(x: 75, y: 85)
        }
        .animation(.easeOut(duration: 0.15), value: angle)
    }
}
