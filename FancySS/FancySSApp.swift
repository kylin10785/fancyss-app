import SwiftUI

@main
struct FancySSApp: App {
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.system.rawValue

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(
                    (AppearanceMode(rawValue: appearanceRaw) ?? .system).colorScheme
                )
        }
    }
}
