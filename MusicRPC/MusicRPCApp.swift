import SwiftUI

@main
struct MusicRPCApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var engine: RPCEngine

    init() {
        let settingsStore = SettingsStore()
        _settings = StateObject(wrappedValue: settingsStore)
        _engine = StateObject(wrappedValue: RPCEngine(settings: settingsStore))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(settings: settings, engine: engine)
        }
    }
}
