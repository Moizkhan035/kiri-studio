import SwiftUI

@main
struct KiriLiDARApp: App {
    @AppStorage("themePreference") private var themePrefRaw = AppThemePreference.system.rawValue

    private var preferredScheme: ColorScheme? {
        AppThemePreference(rawValue: themePrefRaw)?.colorScheme
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(preferredScheme)
        }
    }
}
