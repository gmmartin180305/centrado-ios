import SwiftUI

/// Compara la app contra el pupilómetro (análisis de Bland-Altman) y permite corregir el sesgo de escala.
struct ValidationView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: AppSettings
    @State private var confirmApply = false

    private struct Row: Identifiable {
        let id = UUID()
        let name: String
        let date: Date
        let app: Double
        let ref: Double
        let raw: Double
        var diff: Double { app - ref }
    }

    private var rows: [Row] {
        store.validationPairs.compactMap { pair -> Row? in
            guard let a = pair.m.farPD, let r = pair.m.reference.farPD else { return nil }
            return Row(name: pair.patient, date: pair.m.date, app: a, ref: r, raw: a / max(pair.m.scaleUsed, 0.5))
        }
        .sorted { $0.date > $1.date }
    }

    private var monoDiffs: [Double] {
        store.validationPairs.flatMap { pair -> [Double] in
            var out: [Double] = []
            if let a = pair.m.mono.od, let r = pair.m.reference.monoOD { out.append(a - r) }
            if let a = pair.m.mono.oi, let r = pair.m.reference.monoOI { out.append(a - r) }
            return out
        }
    }

    var body: some View {
        let diffs = rows.map { $0.diff }
        let bias = diffs.mean() ?? 0
        let sd = diffs.sd() ?? 0
        let mae = diffs.map { abs($0) }.mean() ?? 0
        let w05 = diffs.isEmpty ? 0 : Double(diffs.filter { abs($0) <= 0.5 }.count) / Double(diffs.count) * 100
        let w10 = diffs.isEmpty ? 0 : Double(diffs.filter { abs($0) <= 1.0 }.count) / Double(diffs.count) * 100
        let ratio = rows.map { $0.ref / $0.raw }.mean() ?? 1

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Mide al paciente con la app y con el pupilómetro, y escribe el valor del pupilómetro en el resultado. Aquí ves qué tan cerca están.")
                    .font(.subheadline).foregroundColor(Theme.tinta2)

                if rows.isEmpty {
                    Text("Todavía no hay mediciones con referencia.").foregroundColor(Theme.tinta3).card()
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        Stat(title: "Mediciones", value: "\(rows.count)")
                        Stat(title: "Error promedio", value: "\(fmt(mae, 2)) mm")
                        Stat(title: "Sesgo (app − pupilómetro)", value: "\(bias >= 0 ? "+" : "")\(fmt(bias, 2)) mm")
                        Stat(title: "Desviación", value: "\(fmt(sd, 2)) mm")
                        Stat(title: "Dentro de ±0.5 mm", value: "\(fmt(w05, 0)) %")
                        Stat(title: "Dentro de ±1.0 mm", value: "\(fmt(w10, 0)) %")
                    }
                    Text("Límites de acuerdo 95 %: \(fmt(bias - 1.96 * sd, 2)) a \(fmt(bias + 1.96 * sd, 2)) mm")
                        .font(.footnote).foregroundColor(Theme.tinta3)
                    if !monoDiffs.isEmpty {
                        Text("Monoculares: error promedio \(fmt(monoDiffs.map { abs($0) }.mean(), 2)) mm (\(monoDiffs.count) ojos)")
                            .font(.footnote).foregroundColor(Theme.tinta3)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Corrección de escala").font(.system(size: 15, weight: .semibold))
                        Text("Si la app mide siempre un poco de más o de menos, se puede corregir con estos datos. Actual: ×\(String(format: "%.4f", settings.pdScale)).")
                            .font(.footnote).foregroundColor(Theme.tinta3)
                        if rows.count >= 10 {
                            Button("Aplicar ×\(String(format: "%.4f", ratio))") { confirmApply = true }
                                .buttonStyle(PillButtonStyle(background: Theme.azul))
                        } else {
                            Text("Se necesitan al menos 10 mediciones (faltan \(10 - rows.count)).").font(.footnote).foregroundColor(Theme.ambar)
                        }
                        if settings.pdScale != 1 {
                            Button("Quitar corrección") { settings.pdScale = 1 }
                                .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta2))
                        }
                    }
                    .card()

                    VStack(spacing: 0) {
                        ForEach(rows) { r in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                    Text("App \(fmt(r.app)) · Pupilómetro \(fmt(r.ref))").font(.footnote).foregroundColor(Theme.tinta3)
                                }
                                Spacer()
                                Text("\(r.diff >= 0 ? "+" : "")\(fmt(r.diff, 2))").font(.system(size: 16, weight: .bold)).monospacedDigit()
                                    .foregroundColor(abs(r.diff) <= 0.5 ? Theme.ok : abs(r.diff) <= 1 ? Theme.ambar : Theme.rojo)
                            }
                            .padding(.vertical, 10).padding(.horizontal, 14)
                            Divider()
                        }
                    }
                    .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                    ShareLink(item: csv(rows)) { Label("Exportar CSV", systemImage: "tablecells") }
                        .buttonStyle(PillButtonStyle(background: Theme.niebla, foreground: Theme.tinta))
                }
            }
            .padding(16)
        }
        .background(Theme.fondo.ignoresSafeArea())
        .navigationTitle("Validación")
        .confirmationDialog("Esto ajusta todas las mediciones nuevas por ×\(String(format: "%.4f", ratio)). Las anteriores no cambian.",
                            isPresented: $confirmApply, titleVisibility: .visible) {
            Button("Aplicar corrección") { settings.pdScale = ratio }
        }
    }

    private func csv(_ rows: [Row]) -> String {
        var s = "paciente,fecha,dp_app,dp_pupilometro,diferencia\n"
        let f = ISO8601DateFormatter()
        for r in rows {
            let name = r.name.replacingOccurrences(of: ",", with: " ")
            s += "\(name),\(f.string(from: r.date)),\(fmt(r.app, 2)),\(fmt(r.ref, 2)),\(fmt(r.diff, 2))\n"
        }
        return s
    }
}

struct Stat: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundColor(Theme.tinta3)
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit()
        }
        .card()
    }
}
