import SwiftUI

@main
struct ProximityLockApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("Proximity Lock", systemImage: model.menuBarSymbol) {
            MenuBarView(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("Proximity Lock", id: "main") {
            SettingsView(model: model)
        }
        .defaultSize(width: 600, height: 720)
        .windowResizability(.contentSize)
    }
}
