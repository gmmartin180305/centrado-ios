import SwiftUI
import UIKit

enum Theme {
    static let azul = Color(hex: 0x1450C8)
    static let azulHondo = Color(hex: 0x0E3A94)
    static let azulLuz = Color(hex: 0x3D7BFF)
    static let azulClaro = Color(hex: 0x9DB8FF)
    static let marino = Color(hex: 0x071027)
    static let marino2 = Color(hex: 0x0B1736)
    static let marino3 = Color(hex: 0x12224A)
    static let rojo = Color(hex: 0xC92F32)
    static let fondo = Color(hex: 0xFBFCFF)
    static let niebla = Color(hex: 0xF3F6FB)
    static let tinta = Color(hex: 0x0B1220)
    static let tinta2 = Color(hex: 0x46506A)
    static let tinta3 = Color(hex: 0x5F6982)
    static let linea = Color(hex: 0xE3E8F1)
    static let ok = Color(hex: 0x14915A)
    static let ambar = Color(hex: 0xA86400)
    static let ambarFondo = Color(hex: 0xFDF3E1)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

struct PillButtonStyle: ButtonStyle {
    var background: Color
    var foreground: Color = .white
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(background.opacity(configuration.isPressed ? 0.85 : 1))
            .foregroundColor(foreground)
            .clipShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.linea))
            .shadow(color: Theme.marino.opacity(0.06), radius: 12, y: 6)
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

struct WarningRow: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundColor(Color(hex: 0xF5A524))
            Text(text).font(.subheadline).foregroundColor(Color(hex: 0x7A4A00))
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.ambarFondo)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

func fmt(_ v: Double?, _ digits: Int = 1) -> String {
    guard let v = v, v.isFinite else { return "—" }
    return String(format: "%.\(digits)f", v)
}
func round05(_ v: Double?) -> String {
    guard let v = v, v.isFinite else { return "—" }
    return String(format: "%.1f", (v * 2).rounded() / 2)
}
