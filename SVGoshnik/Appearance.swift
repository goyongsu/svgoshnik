import SwiftUI
import AppKit

enum AppTheme: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var preferredScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The app-level appearance also covers native open/save panels and NSAlert.
    /// SwiftUI's preferredColorScheme handles presentation and environment updates.
    @MainActor
    func applyToAppKit() {
        switch self {
        case .system: NSApplication.shared.appearance = nil
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Keep toolbar controls native and monochrome. The system supplies selected,
/// inactive, hovered, disabled and increased-contrast appearances.
struct ThemeControl: View {
    @Binding var theme: AppTheme
    @Environment(\.colorScheme) private var colorScheme

    private var selection: Binding<AppTheme> {
        Binding(get: {
            if theme == .system { return colorScheme == .dark ? .dark : .light }
            return theme
        }, set: { theme = $0 })
    }

    var body: some View {
        Picker("Оформление", selection: selection) {
            Label("Светлая тема", systemImage: "sun.max")
                .labelStyle(.iconOnly)
                .tag(AppTheme.light)
                .help("Светлая тема")
            Label("Тёмная тема", systemImage: "moon")
                .labelStyle(.iconOnly)
                .tag(AppTheme.dark)
                .help("Тёмная тема")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Светлая или тёмная тема")
        .accessibilityLabel("Цветовая тема")
    }
}

/// Custom colors are named asset-catalog colors rather than fixed RGB values.
/// Every asset includes light, dark and increased-contrast variants.
enum AppPalette {
    static let success = Color("StatusSuccess")
    static let warning = Color("StatusWarning")
    static let error = Color("StatusError")
    static let manualInk = Color("OriginManualInk")
    static let manualFill = Color("OriginManualFill")
    static let nounCanvas = Color("NounCanvas")
    static let nounCanvasInk = Color("NounCanvasInk")
    static let inspectorSurface = Color("InspectorSurface")
}

extension TagColor {
    var ink: Color { Color("Tag" + rawValue.capitalized + "Ink") }
    var fill: Color { Color("Tag" + rawValue.capitalized + "Fill") }
}
