import SwiftUI

struct AppearanceView: View {
    @MusicAppearance private var appearance
    @AppStorage("iStreamAnimatedBackground") private var animated = true
    @AppStorage(LiquidGlassAppearance.transparencyKey) private var transparency = LiquidGlassAppearance.defaultTransparency
    @AppStorage(LiquidGlassTint.preferenceKey) private var tint = LiquidGlassTint.themeDefault
    @AppStorage(LiquidGlassColor.accentKey) private var accent = ""
    @AppStorage(LiquidGlassColor.textKey) private var text = ""
    @AppStorage(PageTransitionStyle.preferenceKey) private var transition = PageTransitionStyle.zoom
    @AppStorage(glassHoverPreferenceKey) private var hover = true
    @AppStorage(PlaybackQuality.autoPlayPreferenceKey) private var autoPlayHighestQuality = false
    @AppStorage(MovieCategory.visibilityPreferenceKey) private var showMovieCategories = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                #if os(tvOS)
                Text("Settings").font(.system(size: 56, weight: .bold)).accessibilityAddTraits(.isHeader)
                #endif
                GlassPanel(title: "Movies") {
                    Toggle("Show Movie Categories", isOn: $showMovieCategories)
                        .accessibilityIdentifier("settings.movieCategories")
                }
                GlassPanel(title: "Playback") {
                    Toggle("Automatically Play the Highest Quality Source", isOn: $autoPlayHighestQuality)
                }
                #if os(tvOS)
                TVAppIconView()
                #endif
                VStack(alignment: .leading, spacing: 20) {
                    Text("Glass surfaces").font(.title2.bold())
                    Picker("Tint", selection: $tint) {
                        ForEach(LiquidGlassTint.allCases) { Text($0.label).tag($0) }
                    }
                    HStack {
                        Text("Transparency")
                        #if os(tvOS)
                        Button("Less") { transparency = max(0, transparency - 10) }
                        Button("More") { transparency = min(100, transparency + 10) }
                        #else
                        Slider(value: $transparency, in: 0...100, step: 1).accessibilityLabel("Glass transparency")
                        #endif
                        Text("\(Int(transparency))%").monospacedDigit()
                    }
                    GlassColorControl(title: "Accent Color", saved: $accent, defaultHex: LiquidGlassColor.defaultAccent)
                    GlassColorControl(title: "Text Color", saved: $text, defaultHex: LiquidGlassColor.defaultText)
                    Toggle("Hover highlights", isOn: $hover)
                    Picker("Page transitions", selection: $transition) {
                        ForEach(PageTransitionStyle.allCases) { Text($0.label).tag($0) }
                    }
                }.padding(24).musicGlass(appearance, radius: 24)
                VStack(alignment: .leading, spacing: 20) {
                    Text("Animated background").font(.title2.bold())
                    Toggle("Use Animated Gradient", isOn: $animated)
                    AnimatedGradientSettings()
                    Text("Animation pauses when the app is inactive and respects Reduce Motion. Reduce Transparency uses an opaque background.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(24).musicGlass(appearance, radius: 24)
                UpdatesView()
            }.frame(maxWidth: 900).padding(28).frame(maxWidth: .infinity)
        }
        .streamPageBackground().foregroundStyle(appearance.text).navigationTitle("Settings")
    }
}
