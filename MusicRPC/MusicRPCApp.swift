import SwiftUI

@main
struct MusicRPCApp: App {
    @StateObject private var settings: SettingsStore
    @StateObject private var engine: RPCEngine

    init() {
        Appearance.apply()
        let store = SettingsStore()
        _settings = StateObject(wrappedValue: store)
        _engine = StateObject(wrappedValue: RPCEngine(settings: store))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(settings: settings, engine: engine)
        }
    }
}
