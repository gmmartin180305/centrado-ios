import SwiftUI
import ARKit

struct ARPreview: UIViewRepresentable {
    let session: ARSession
    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        v.session = session
        v.automaticallyUpdatesLighting = false
        v.rendersCameraGrain = false
        return v
    }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

struct CaptureView: View {
    @ObservedObject var ctl: FaceCaptureController
    @EnvironmentObject var settings: AppSettings
    let onCancel: () -> Void
    @State private var noLidar = false

    var body: some View {
        ZStack {
            ARPreview(session: ctl.session).ignoresSafeArea()

            LinearGradient(colors: [.clear, Theme.marino.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    RoundIcon(system: "xmark", action: onCancel)
                    Text(ctl.status.message)
                        .font(.system(size: 17, weight: .bold))
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 12).padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .background(ctl.status.ready ? Theme.ok : Color.white)
                        .foregroundColor(ctl.status.ready ? .white : Theme.tinta)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .animation(.easeOut(duration: 0.2), value: ctl.status.ready)
                    RoundIcon(system: settings.voiceGuide ? "speaker.wave.2.fill" : "speaker.slash.fill") {
                        settings.voiceGuide.toggle()
                        ctl.voiceEnabled = settings.voiceGuide
                        if !settings.voiceGuide { Voice.shared.stop() }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)

                Spacer()

                HStack(spacing: 6) {
                    StatusPill(label: "Rostro", grade: ctl.status.face)
                    StatusPill(label: "Derecho", grade: ctl.status.level)
                    StatusPill(label: "De frente", grade: ctl.status.front)
                    StatusPill(label: "Altura", grade: ctl.status.height)
                }
                if ctl.source == .rear {
                    Text("Cámara trasera: tú ves la pantalla. Pídele al paciente que mire la lente de la cámara.")
                        .font(.footnote).foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                HStack(spacing: 6) {
                    StatusPill(label: ctl.status.distanceCm.map { "\($0) cm" } ?? "Distancia", grade: ctl.status.distance)
                    if ctl.source == .front { StatusPill(label: "Mirada", grade: ctl.status.gaze) }
                    StatusPill(label: "Quieto", grade: ctl.status.still)
                }

                HStack {
                    Toggle(isOn: Binding(get: { settings.autoCapture }, set: { settings.autoCapture = $0; ctl.autoCapture = $0 })) {
                        Text("Captura\nautomática").font(.caption).foregroundColor(.white)
                    }
                    .toggleStyle(.switch)
                    .tint(Theme.azulLuz)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: { ctl.triggerCapture() }) {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.35), lineWidth: 5)
                            Circle().trim(from: 0, to: ctl.holdProgress)
                                .stroke(Color(hex: 0x2FD08A), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Circle().fill(Color.white).padding(11)
                        }
                        .frame(width: 84, height: 84)
                    }
                    .accessibilityLabel("Capturar")

                    HStack {
                        Spacer()
                        Button {
                            if ctl.source == .front && !FaceCaptureController.rearSupported { noLidar = true; return }
                            ctl.flip()
                            settings.cameraSource = ctl.source
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .frame(width: 56, height: 56)
                                .background(Color.white.opacity(0.18))
                                .foregroundColor(.white)
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Voltear cámara")
                        .disabled(ctl.phase != .live)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }

            if ctl.phase != .live {
                if ctl.source == .front {
                    BurstOverlay(phase: ctl.phase, progress: ctl.burstProgress, side: settings.cameraSide)
                } else {
                    RearBurstOverlay(phase: ctl.phase, progress: ctl.burstProgress)
                }
            }
        }
        .statusBarHidden(true)
        .alert("Este celular no tiene LiDAR", isPresented: $noLidar) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text("La cámara trasera necesita el sensor LiDAR (iPhone Pro o iPad Pro). Sigue con la cámara frontal; la guía por voz te dice qué hacer.")
        }
        .onAppear {
            ctl.autoCapture = settings.autoCapture
            ctl.voiceEnabled = settings.voiceGuide
            ctl.rearLight = settings.rearLight
            ctl.configure(source: settings.cameraSource)
            ctl.framesTarget = settings.framesPerCapture
            ctl.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            ctl.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

/// Durante la ráfaga la pantalla se pone negra con una luz blanca junto a la cámara:
/// así el reflejo corneal queda prácticamente en el eje de la cámara, como en un pupilómetro.
struct BurstOverlay: View {
    let phase: FaceCaptureController.Phase
    let progress: Double
    let side: CameraSide

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            light
            VStack(spacing: 14) {
                if phase == .bursting {
                    Text("Mira la cámara").font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                    ProgressView(value: progress).tint(Theme.azulLuz).frame(width: 180)
                } else {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    Text("Calculando…").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                }
            }
        }
    }

    @ViewBuilder private var light: some View {
        let patch = RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white)
        switch side {
        case .top:
            VStack { patch.frame(width: 140, height: 46).padding(.top, 2); Spacer() }
        case .left:
            HStack { patch.frame(width: 46, height: 140).padding(.leading, 2); Spacer() }
        case .right:
            HStack { Spacer(); patch.frame(width: 46, height: 140).padding(.trailing, 2) }
        }
    }
}

/// Con la cámara trasera la pantalla mira al óptico: solo se muestra el avance.
struct RearBurstOverlay: View {
    let phase: FaceCaptureController.Phase
    let progress: Double

    var body: some View {
        VStack {
            VStack(spacing: 10) {
                if phase == .bursting {
                    Text("Capturando… que no se mueva").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    ProgressView(value: progress).tint(Theme.azulLuz).frame(width: 200)
                } else {
                    ProgressView().tint(.white)
                    Text("Calculando…").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                }
            }
            .padding(18)
            .background(Theme.marino.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.top, 70)
            Spacer()
        }
    }
}

struct StatusPill: View {
    let label: String
    let grade: Grade
    var color: Color {
        switch grade {
        case .ok: return Color(hex: 0x2FD08A)
        case .mid: return Color(hex: 0xF5A524)
        case .bad: return Color(hex: 0xFF5A5D)
        case .none: return Color.white.opacity(0.35)
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.system(size: 13, weight: .semibold))
        }
        .padding(.vertical, 6).padding(.horizontal, 10)
        .background(Color.white.opacity(0.14))
        .foregroundColor(grade == .ok ? .white : Color.white.opacity(0.75))
        .clipShape(Capsule())
    }
}

struct RoundIcon: View {
    let system: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 17, weight: .bold))
                .frame(width: 44, height: 44)
                .background(Theme.marino.opacity(0.6))
                .foregroundColor(.white)
                .clipShape(Circle())
        }
    }
}
