import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@propertyWrapper
struct MusicAppearance: DynamicProperty {
    @AppStorage(LiquidGlassColor.textKey) private var text = ""
    @AppStorage(LiquidGlassColor.accentKey) private var accent = ""
    var wrappedValue: MusicTheme { MusicTheme(customText: text, customAccent: accent) }
}
struct MusicTheme {
    let customText: String
    let customAccent: String
    let surface = Color(red: 0.12, green: 0.17, blue: 0.28)
    var text: Color { LiquidGlassColor.color(customText) ?? Color(red: 242/255, green: 247/255, blue: 1) }
    var accent: Color { LiquidGlassColor.color(customAccent) ?? Color(red: 171/255, green: 227/255, blue: 1) }
}

enum LiquidGlassColor {
    static let textKey = "LiquidGlassTextColor"
    static let accentKey = "LiquidGlassAccentColor"
    static let defaultText = "#F2F7FF"
    static let defaultAccent = "#ABE3FF"

    static func hex(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        return "#" + digits.uppercased()
    }

    static func color(_ saved: String) -> Color? {
        guard let hex = hex(saved), let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    #if !os(tvOS)
    static func hex(_ color: Color) -> String? {
        #if os(macOS)
        guard let resolved = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let components = [resolved.redComponent, resolved.greenComponent, resolved.blueComponent]
        #else
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        let components = [red, green, blue]
        #endif
        guard components.allSatisfy(\.isFinite) else { return nil }
        let rgb = components.map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])
    }
    #endif
}

enum LiquidGlassAppearance {
    static let transparencyKey = "LiquidGlassTransparency"
    static let defaultTransparency = 40.0

    static func density(_ transparency: Double) -> Double {
        1 - min(100, max(0, transparency.isFinite ? transparency : defaultTransparency)) / 100
    }
}

enum LiquidGlassTint: String, CaseIterable, Identifiable {
    static let preferenceKey = "LiquidGlassTint"
    case themeDefault, none, blue, mint, violet, rose, amber

    var id: Self { self }
    var label: String {
        switch self {
        case .themeDefault: "Match Accent"
        case .none: "No Tint"
        default: rawValue.capitalized
        }
    }

    func color(for theme: MusicTheme) -> Color? {
        switch self {
        case .themeDefault: theme.accent
        case .none: nil
        case .blue: Color(red: 0.41, green: 0.70, blue: 1)
        case .mint: Color(red: 0.43, green: 0.93, blue: 0.74)
        case .violet: Color(red: 0.72, green: 0.59, blue: 1)
        case .rose: Color(red: 1, green: 0.53, blue: 0.72)
        case .amber: Color(red: 1, green: 0.73, blue: 0.38)
        }
    }
}

private struct MusicGlassSurface: ViewModifier {
    let theme: MusicTheme
    let radius: CGFloat
    let interactive: Bool
    @AppStorage(LiquidGlassAppearance.transparencyKey) private var transparency = LiquidGlassAppearance.defaultTransparency
    @AppStorage(LiquidGlassTint.preferenceKey) private var tint = LiquidGlassTint.themeDefault
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let density = reduceTransparency ? 1 : LiquidGlassAppearance.density(transparency)
        let shape = RoundedRectangle(cornerRadius: radius)
        let color = tint.color(for: theme)
        let edgeColor = color ?? .white
        let base = tint == .themeDefault ? theme.surface : Color(white: 0.12)
        let edge = 0.38 + (1 - density) * 0.28
        let sheen = 0.12 * (1.2 - density * 0.45)
        content.background {
            ZStack {
                if reduceTransparency {
                    shape.fill(base)
                } else if #available(macOS 26, iOS 26, tvOS 26, *) {
                    let variant: Glass = density > 0.65 ? .regular : .clear
                    let material = color.map { variant.tint($0.opacity(0.04 + density * 0.13)) } ?? variant
                    Color.clear.glassEffect(material.interactive(interactive), in: shape)

                } else {
                    shape.fill(.thinMaterial).opacity(0.42 + density * 0.50)
                }

                shape.fill(base.opacity(0.08 + density * 0.63))
                if let color, !reduceTransparency {
                    shape.fill(color.opacity(0.04 + density * 0.06))
                }
                shape.fill(.linearGradient(
                    colors: [.white.opacity(sheen), edgeColor.opacity(sheen * 0.2), .clear],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                shape.strokeBorder(.linearGradient(
                    stops: [.init(color: .white.opacity(edge), location: 0),
                            .init(color: edgeColor.opacity(edge * 0.56), location: 0.26),
                            .init(color: .white.opacity(0.08), location: 0.54),
                            .init(color: edgeColor.opacity(edge * 0.46), location: 1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                shape.inset(by: 1.25).strokeBorder(.linearGradient(
                    colors: [.white.opacity(0.14), .clear, .black.opacity(0.24)],
                    startPoint: .top, endPoint: .bottom
                ), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.26), radius: 12, y: 5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    func musicGlass(_ theme: MusicTheme, radius: CGFloat, interactive: Bool = false) -> some View {
        modifier(MusicGlassSurface(theme: theme, radius: radius, interactive: interactive))
            .glassHover(radius: radius, when: interactive)
    }

    func musicSheet(_ theme: MusicTheme) -> some View {
        foregroundStyle(theme.text)
            .musicGlass(theme, radius: 24)
            .presentationBackground(.clear)
    }
}

struct GlassColorControl: View {
    let title: String
    @Binding var saved: String
    let defaultHex: String
    @State private var input = ""
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { picker; Spacer(minLength: 8); controls }
                VStack(alignment: .leading, spacing: 8) { picker; controls }
            }
            if invalid { Text("Enter a six-digit hex color, such as " + defaultHex + ".").font(.caption) }
        }
        .font(.callout)
        .onChange(of: saved, initial: true) { _, value in input = value; invalid = false }
    }

    @ViewBuilder private var picker: some View {
        let color = LiquidGlassColor.color(saved) ?? LiquidGlassColor.color(defaultHex) ?? .white
        #if os(tvOS)
        HStack {
            Text(title)
            Circle().fill(color).frame(width: 24, height: 24).accessibilityHidden(true)
        }
        #else
        ColorPicker(title, selection: Binding(get: { color }, set: {
            if let hex = LiquidGlassColor.hex($0) { saved = hex }
        }), supportsOpacity: false)
        #endif
    }

    private var controls: some View {
        HStack {
            TextField(defaultHex, text: $input)
                .accessibilityLabel(title + " hex value")
                .font(.body.monospaced())
                #if !os(tvOS)
                .frame(width: 92)
                #endif
                .onSubmit(apply)
            Button("Apply", action: apply)
                .accessibilityLabel("Apply " + title)
                .disabled(input.isEmpty)
            Button("Reset") { saved = ""; input = ""; invalid = false }
                .accessibilityLabel("Reset " + title)
                .disabled(saved.isEmpty && input.isEmpty)
        }
    }

    private func apply() {
        guard let hex = LiquidGlassColor.hex(input) else { invalid = true; return }
        saved = hex
        input = hex
        invalid = false
    }
}
