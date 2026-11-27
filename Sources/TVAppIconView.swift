#if os(tvOS)
import SwiftUI
import UIKit

struct TVAppIconView: View {
    private enum Icon: String, CaseIterable, Identifiable {
        case prism = "Prism", aurora = "Aurora", magenta = "Magenta"
        var id: Self { self }
        var assetName: String? { self == .prism ? nil : rawValue }
    }

    @State private var selected: Icon = .prism
    @State private var changing = false
    @State private var error: String?

    var body: some View {
        GlassPanel(title: "App Icon") {
            HStack(spacing: 34) {
                ForEach(Icon.allCases) { icon in
                    Button { changeIcon(icon) } label: {
                        VStack(spacing: 10) {
                            Image(icon.rawValue + "Preview").resizable().aspectRatio(5.0 / 3.0, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Label(icon.rawValue, systemImage: selected == icon ? "checkmark.circle.fill" : "circle")
                        }.frame(maxWidth: 215)
                    }
                    .accessibilityAddTraits(selected == icon ? [.isSelected] : [])
                }
            }.disabled(changing)
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
        .onAppear {
            selected = UIApplication.shared.alternateIconName.flatMap(Icon.init(rawValue:)) ?? .prism
        }
    }

    private func changeIcon(_ icon: Icon) {
        guard icon != selected, !changing else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            error = "This installation can’t change its Home Screen icon."
            return
        }
        changing = true
        error = nil
        UIApplication.shared.setAlternateIconName(icon.assetName) { result in
            Task { @MainActor in
                changing = false
                if let result { error = result.localizedDescription }
                else { selected = icon }
            }
        }
    }
}
#endif
