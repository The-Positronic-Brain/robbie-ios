import SwiftUI
import UIKit

extension Color {
    /// A colour from 0xRRGGBB for each appearance.
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/**
 The brand palette (Android `Theme.kt`). Positronic Navy is structure and text, Synapse Cyan is
 what you press, Memory Gold is human authority and nothing else, Slate is metadata.
 */
enum Theme {
    static let primary = Color.dynamic(0x0B1638, 0x16C7D9)
    static let onPrimary = Color.dynamic(0xF7FAFC, 0x00272C)
    static let primaryContainer = Color.dynamic(0xDCF6F9, 0x0A3F47)
    static let onPrimaryContainer = Color.dynamic(0x0B1638, 0xB6EEF5)
    static let secondary = Color.dynamic(0x0E8C99, 0x7FD6E0)
    static let background = Color.dynamic(0xF7FAFC, 0x070E20)
    static let onBackground = Color.dynamic(0x0B1638, 0xE3E8F0)
    static let surface = Color.dynamic(0xFFFFFF, 0x0B1638)
    static let dock = Color.dynamic(0xEEEFF1, 0x0D1B41)
    static let onSurface = Color.dynamic(0x0B1638, 0xE3E8F0)
    static let surfaceVariant = Color.dynamic(0xE7ECF2, 0x1B2646)
    static let onSurfaceVariant = Color.dynamic(0x53627A, 0xA9B4C7)
    static let outline = Color.dynamic(0x53627A, 0x8C99AE)
    static let outlineVariant = Color.dynamic(0xC5CEDA, 0x2C3757)
    static let error = Color.dynamic(0xE5484D, 0xFF8A8D)
    static let errorContainer = Color.dynamic(0xFFE3E3, 0x5C1A1C)
    static let onErrorContainer = Color.dynamic(0x5C1A1C, 0xFFDAD9)
    /// Memory Gold: a line a person corrected, a claim a person accepted.
    static let humanAuthority = Color.dynamic(0x8A6100, 0xF4B942)
    /// A recording has to read as live from across a room.
    static let recording = Color.dynamic(0xE5484D, 0xFF8A8D)
}

/// The type scale, on the system's text styles so that Dynamic Type moves all of it.
enum RobbieFont {
    static let headlineMedium = Font.title.weight(.semibold)
    static let headlineSmall = Font.title2.weight(.semibold)
    static let titleLarge = Font.title2
    static let titleMedium = Font.callout.weight(.semibold)
    static let titleSmall = Font.subheadline.weight(.semibold)
    static let bodyLarge = Font.body
    static let bodyMedium = Font.subheadline
    static let bodySmall = Font.footnote
    static let labelLarge = Font.subheadline.weight(.medium)
    static let labelMedium = Font.caption.weight(.medium)
    static let labelSmall = Font.caption2.weight(.medium)
}

/// The filled, rounded button of the one main action on a screen.
struct FilledButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        FilledLabel(configuration: configuration, minHeight: minHeight)
    }

    private struct FilledLabel: View {
        let configuration: ButtonStyleConfiguration
        let minHeight: CGFloat
        @Environment(\.isEnabled) var enabled

        var body: some View {
            configuration.label
                .font(RobbieFont.titleMedium)
                .foregroundStyle(enabled ? Theme.onPrimary : Theme.onSurfaceVariant)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .background(enabled ? Theme.primary : Theme.surfaceVariant, in: Capsule())
                .opacity(configuration.isPressed ? 0.8 : 1)
        }
    }
}

struct OutlinedButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        OutlinedLabel(configuration: configuration, minHeight: minHeight)
    }

    private struct OutlinedLabel: View {
        let configuration: ButtonStyleConfiguration
        let minHeight: CGFloat
        @Environment(\.isEnabled) var enabled

        var body: some View {
            configuration.label
                .font(RobbieFont.labelLarge)
                .multilineTextAlignment(.center)
                .foregroundStyle(enabled ? Theme.primary : Theme.onSurfaceVariant)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .overlay(Capsule().stroke(Theme.outlineVariant, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}
