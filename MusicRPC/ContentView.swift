import SwiftUI

struct ContentView: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var engine: RPCEngine
    @State private var discordToken = ""
    @State private var isEditingToken = false

    init() {
        _engine = StateObject(wrappedValue: RPCEngine(settings: SettingsStore()))
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Discord Integration")) {
                    SecureField("Discord Token", text: $discordToken)
                    Button("Save Token") {
                        Keychain.set(discordToken, for: "discord.token")
                    }
                    
                    Toggle("Enable RPC", isOn: $settings.config.enabled)
                }

                Section(header: Text("Sources")) {
                    Toggle("Apple Music", isOn: $settings.config.showAppleMusic)
                    Toggle("Spotify", isOn: $settings.config.showSpotify)
                    if settings.config.showSpotify {
                        TextField("Spotify Client ID", text: $settings.config.spotifyClientID)
                    }
                }

                Section(header: Text("Application & Appearance")) {
                    TextField("Discord Application ID", text: $settings.config.applicationID)
                    TextField("Activity Name", text: $settings.config.activityName)
                    Toggle("Show Artwork", isOn: $settings.config.showArtwork)
                    Toggle("Show Timestamps", isOn: $settings.config.showTimestamps)
                }

                Section(header: Text("Status")) {
                    Text(engine.statusMessage)
                        .foregroundColor(.secondary)
                    
                    if engine.running {
                        Button("Stop RPC") {
                            engine.stop()
                        }
                        .foregroundColor(.red)
                    } else {
                        Button("Start RPC") {
                            engine.start()
                        }
                        .foregroundColor(.accentColor)
                    }
                }
            }
            .navigationTitle("MusicRPC")
            .onAppear {
                discordToken = Keychain.get("discord.token") ?? ""
            }
        }
    }
}
