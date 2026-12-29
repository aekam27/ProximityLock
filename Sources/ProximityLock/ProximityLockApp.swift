import SwiftUI

@main
enum ProximityLockMain {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--replay" {
            let replay = SignalReplay.run()
            print(replay.summary)
            if !replay.passed { exit(1) }
            return
        }
        ProximityLockApp.main()
    }
}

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
