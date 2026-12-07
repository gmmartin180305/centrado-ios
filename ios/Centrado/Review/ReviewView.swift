import SwiftUI
import simd

struct ReviewView: View {
    @ObservedObject var flow: MeasureFlow
    let onExit: () -> Void
    @State private var target = ViewTarget(id: 0, center: .zero, span: 100)
    @State private var counter = 0
    @State private var command: CanvasCommand?

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button(action: onExit) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                        .frame(width: 40, height: 40).background(Theme.niebla).clipShape(Circle())
                }
                Spacer()
                Text(livePD).font(.system(size: 15, weight: .bold)).monospacedDigit()
                    .padding(.vertical, 9).padding(.horizontal, 14)
                    .background(Theme.azul.opacity(0.08)).foregroundColor(Theme.azul).clipShape(Capsule())
            }

            stepCard
            progress

            if let img = flow.reviewImage {
                ZStack(alignment: .topTrailing) {
                    MarkCanvas(image: img,
                               editing: flow.current != nil,
                               guide: flow.current?.guide ?? .iris,
                               guideColor: flow.current?.color ?? .systemBlue,
                               guideAngle: flow.eyeAngle,
                               irisRadius: flow.irisDisplayRadius,
                               markers: flow.markerSpecs,
                               lines: flow.lineSpecs,
                               target: target,
                               command: $command,
                               onCenter: { flow.updateCurrent($0) },
                               onTapMarker: { i in
                                   let keys = flow.markerKeys
                                   if i < keys.count { flow.edit(keys[i]) }
                               })
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .frame(maxHeight: .infinity)

                    VStack(spacing: 8) {
                        CircleButton(system: "plus") { command = CanvasCommand(kind: .zoomIn) }
                        CircleButton(system: "minus") { command = CanvasCommand(kind: .zoomOut) }
                    }
                    .padding(10)
                }
            }

            if flow.current != nil {
                HStack(spacing: 8) {
                    Text("Ajuste fino").font(.caption).foregroundColor(Theme.tinta3)
                    Spacer()
                    ForEach(0..<nudges.count, id: \.self) { i in
                        Button(action: { command = CanvasCommand(kind: .nudge(nudges[i].1, nudges[i].2)) }) {
                            Image(systemName: nudges[i].0).font(.system(size: 14, weight: .bold))
                                .frame(width: 40, height: 34).background(Theme.niebla).clipShape(Capsule())
                        }
                    }
                }
            } else {
                Text("Toca un punto para corregirlo").font(.footnote).foregroundColor(Theme.tinta3)
            }

            if flow.current != nil && flow.detectedPending >= 2 {
                Button("Se ve bien: aceptar los \(flow.detectedPending) puntos detectados") { flow.acceptDetected() }
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.azul)
            }

            HStack(spacing: 10) {
                if flow.current != nil {
                    Button("Atrás") { flow.back() }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta2))
                        .frame(maxWidth: 130)
                    Button("Confirmar") { flow.confirmCurrent() }
                        .buttonStyle(PillButtonStyle(background: Theme.azul))
                } else {
                    Button("Ver resultados") { flow.finishReview() }
                        .buttonStyle(PillButtonStyle(background: Theme.rojo))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.fondo.ignoresSafeArea())
        .onAppear { focus() }
        .onChange(of: flow.current) { _ in focus() }
    }

    private var nudges: [(String, CGFloat, CGFloat)] {
        [("arrow.left", -0.25, 0), ("arrow.up", 0, -0.25), ("arrow.down", 0, 0.25), ("arrow.right", 0.25, 0)]
    }

    private var livePD: String {
        flow.buildPreview()
    }

    private func focus() {
        counter += 1
        target = ViewTarget(id: counter, center: flow.focusCenter, span: flow.focusSpan)
    }

    private var stepCard: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.niebla)
                Image(systemName: flow.current == nil ? "checkmark.circle.fill" : (flow.current!.isPupil ? "eye" : "eyeglasses"))
                    .font(.system(size: 28)).foregroundColor(flow.current == nil ? Theme.ok : Color(flow.current!.color))
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stepCount).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.azul)
                    if let c = flow.current { chip(for: c) }
                }
                Text(flow.current?.title ?? "Todo listo").font(.system(size: 17, weight: .bold)).foregroundColor(Theme.tinta)
                Text(flow.current?.hint(reflex: flow.settings.centerRef == .reflex) ?? "Revisa los puntos y ve a los resultados.")
                    .font(.system(size: 14)).foregroundColor(Theme.tinta2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .card()
    }

    private var stepCount: String {
        guard let c = flow.current, let i = flow.steps.firstIndex(of: c) else { return "REVISIÓN" }
        return "PASO \(i + 1) DE \(flow.steps.count)"
    }

    @ViewBuilder private func chip(for c: MarkStep) -> some View {
        if flow.moved.contains(c) {
            ChipView(text: "Ajustado", color: Theme.azul)
        } else if flow.autoSteps.contains(c) {
            ChipView(text: "Detectado · verifica", color: Theme.ok)
        } else {
            ChipView(text: "Colócalo tú", color: Theme.ambar)
        }
    }

    private var progress: some View {
        HStack(spacing: 5) {
            ForEach(flow.steps) { s in
                Capsule()
                    .fill(flow.confirmed.contains(s) ? Theme.azul : (s == flow.current ? Theme.azulClaro : Theme.linea))
                    .frame(height: 5)
            }
        }
    }
}

struct ChipView: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold))
            .padding(.vertical, 2).padding(.horizontal, 8)
            .background(color.opacity(0.1)).foregroundColor(color).clipShape(Capsule())
    }
}

struct CircleButton: View {
    let system: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 17, weight: .bold))
                .frame(width: 40, height: 40).background(Color.white.opacity(0.92))
                .foregroundColor(Theme.tinta).clipShape(Circle())
                .shadow(color: Theme.marino.opacity(0.25), radius: 6, y: 3)
        }
    }
}

extension MeasureFlow {
    /// DP de lejos con los puntos actuales (para mostrarla mientras se marca).
    func buildPreview() -> String {
        guard let first = captures.first else { return "DP —" }
        var delta = 0.0
        if let q1 = points[.pupilOD], let q2 = points[.pupilOI], moved.contains(.pupilOD) || moved.contains(.pupilOI) {
            let p0a = first.bestOD.pupilPx, p0b = first.bestOI.pupilPx
            let d0 = Double(simd_length(p0a - p0b))
            let d1 = Double(hypot(q1.x - q2.x, q1.y - q2.y))
            if d0 > 0 { delta = first.farPD * (d1 / d0 - 1) }
        }
        let far = (captures.map { $0.farPD }.median() ?? first.farPD) + delta
        return String(format: "DP %.1f", far)
    }
}
