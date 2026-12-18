import SwiftUI
import UIKit

/// Graphite: the same grey and white palette as the website.
enum Theme {
    static let bg = dynamic(light: 0xF7F7F8, dark: 0x151517)
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x1D1D20)
    static let raised2 = dynamic(light: 0xECECEF, dark: 0x26262A)
    static let line = dynamic(light: 0xE2E2E6, dark: 0x2B2B30)
    static let text = dynamic(light: 0x18181B, dark: 0xF4F4F5)
    static let muted = dynamic(light: 0x3F3F46, dark: 0xC9C9CF)
    static let weak = dynamic(light: 0x6F6F78, dark: 0x85858E)
    /// The accent is the text colour, so buttons read as ink on paper.
    static let accent = text
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x151517)
    static let danger = dynamic(light: 0xC2410C, dark: 0xF59E7A)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// The app's look setting: follow the system, or force light or dark.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// The Local Code mark: the ringed planet from the app icon.
struct PlanetMark: View {
    var size: CGFloat = 44

    var body: some View {
        Image("Logo")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension View {
    func card(radius: CGFloat = 16) -> some View {
        background(Theme.raised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}
