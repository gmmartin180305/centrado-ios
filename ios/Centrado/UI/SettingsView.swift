import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Punto de centrado", selection: $settings.centerRef) {
                        ForEach(CenterReference.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("El reflejo corneal es lo que mide un pupilómetro. El centro del iris suele quedar unas décimas hacia la sien.")
                }

                Section("Valores ópticos") {
                    Stepper(value: $settings.crMM, in: 10...16, step: 0.5) { row("Córnea → centro de rotación", "\(fmt(settings.crMM)) mm") }
                    Stepper(value: $settings.vertexMM, in: 6...20, step: 0.5) { row("Vértice si no se puede medir", "\(fmt(settings.vertexMM)) mm") }
                    Stepper(value: $settings.pantoDeg, in: 0...20, step: 1) { row("Pantoscópico si no se puede medir", "\(fmt(settings.pantoDeg, 0))°") }
                    if settings.levelOffset != 0 {
                        HStack {
                            row("Calibración del nivel", String(format: "%.1f°", settings.levelOffset))
                            Button("Quitar") { settings.levelOffset = 0 }
                        }
                    }
                    Stepper(value: $settings.readingCm, in: 25...60, step: 1) { row("Distancia de lectura", "\(fmt(settings.readingCm, 0)) cm") }
                }

                Section {
                    Toggle("Captura automática", isOn: $settings.autoCapture)
                    Toggle("Guía por voz", isOn: $settings.voiceGuide)
                    if FaceCaptureController.rearSupported {
                        Picker("Cámara al empezar", selection: $settings.cameraSource) {
                            ForEach(CaptureSource.allCases) { Text($0.label).tag($0) }
                        }
                        Toggle("Luz trasera al capturar", isOn: $settings.rearLight)
                    }
                    Picker("Fotos por captura", selection: $settings.framesPerCapture) {
                        Text("8").tag(8)
                        Text("12").tag(12)
                        Text("16").tag(16)
                        Text("20").tag(20)
                    }
                    Toggle("Medir armazón (A, B, DBL)", isOn: $settings.measureFrame)
                    Picker("Cámara frontal (en vertical)", selection: $settings.cameraSide) {
                        ForEach(CameraSide.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Captura")
                } footer: {
                    Text("En iPhone la cámara está arriba. En algunos iPad recientes está en el costado: elige ese lado para que la luz de captura quede junto a la cámara.")
                }

                Section {
                    row("Corrección de escala", "×" + String(format: "%.4f", settings.pdScale))
                    if settings.pdScale != 1 { Button("Quitar corrección") { settings.pdScale = 1 } }
                } footer: {
                    Text("Se calcula en Validación a partir de mediciones con pupilómetro.")
                }

                Section("Cómo se calcula") {
                    Text("La cámara TrueDepth mide la distancia a la cara con su mapa de profundidad. Se localiza el reflejo corneal de cada ojo, se lleva a 3D y se ubica el centro de rotación 13.5 mm detrás de la córnea. La DP de lejos es la distancia horizontal entre los dos centros de rotación, así que no importa que el paciente mire de cerca a la cámara. Las alturas, el vértice y el pantoscópico salen del plano del armazón medido en 3D.")
                        .font(.footnote).foregroundColor(Theme.tinta2)
                }
            }
            .navigationTitle("Ajustes")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundColor(Theme.tinta3).monospacedDigit() }
    }
}
