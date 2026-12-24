import SwiftUI

@main
struct NoReelsApp: App {
    init() {
        SettingsKey.registerDefaults()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}
