import SwiftUI

@main
struct MusicRPCApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var engine: RPCEngine

    init() {
        let s = SettingsStore()
        _settings = StateObject(wrappedValue: s)
        _engine = StateObject(wrappedValue: RPCEngine(settings: s))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(engine)
        }
    }
}
