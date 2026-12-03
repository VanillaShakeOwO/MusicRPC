import SwiftUI

struct ContentView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var engine: RPCEngine
    @State private var tokenInput = ""

    var body: some View {
        NavigationView {
            Form {
                Section("Status") {
                    StatusRow(gateway: engine.gateway)
                    Button(engine.running ? "Stop" : "Start") {
                        engine.running ? engine.stop() : engine.start()
                    }
                    if let t = engine.track {
                        Text("\(t.source.rawValue): \(t.title) – \(t.artist)").font(.footnote)
                    } else { Text("Nothing playing").font(.footnote).foregroundStyle(.secondary) }
                }

                Section("Discord") {
                    SecureField("Account token", text: $tokenInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save token") {
                        Keychain.set(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                        tokenInput = ""
                    }
                    TextField("Application ID (for album art)", text: $settings.config.applicationID)
                        .keyboardType(.numberPad)
                    Picker("Status", selection: $settings.config.status) {
                        Text("Online").tag("online"); Text("Idle").tag("idle"); Text("Do Not Disturb").tag("dnd")
                    }
                }

                Section("Sources") {
                    Toggle("Show presence", isOn: $settings.config.enabled)
                    Toggle("Apple Music", isOn: $settings.config.showAppleMusic)
                        .onChange(of: settings.config.showAppleMusic) { on in
                            if on { Task { _ = await AppleMusicSource.requestAccess() } }
                        }
                    Toggle("Spotify", isOn: $settings.config.showSpotify)
                    if settings.config.showSpotify {
                        TextField("Spotify Client ID", text: $settings.config.spotifyClientID)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if engine.spotify.loggedIn {
                            Button("Log out of Spotify", role: .destructive) { engine.spotify.logout() }
                        } else {
                            Button("Log in to Spotify") {
                                Task { await engine.spotify.login(clientID: settings.config.spotifyClientID) }
                            }
                        }
                    }
                }

                Section(header: Text("Customize"), footer: Text("Placeholders: {title} {artist} {album} {app}")) {
                    TextField("Activity name", text: $settings.config.activityName)
                    TextField("Line 1 (details)", text: $settings.config.details)
                    TextField("Line 2 (state)", text: $settings.config.state)
                    TextField("Artwork hover text", text: $settings.config.largeText)
                    TextField("Idle / Paused status text", text: $settings.config.idleText)
                    Toggle("Album artwork", isOn: $settings.config.showArtwork)
                    Toggle("Progress bar", isOn: $settings.config.showTimestamps)
                    Toggle("Small icon badge", isOn: $settings.config.showSmallBadge)
                    if settings.config.showSmallBadge {
                        TextField("Small badge hover text", text: $settings.config.smallBadgeText)
                    }
                }
            }
            .navigationTitle("Music RPC")
        }
    }
}

struct StatusRow: View {
    @ObservedObject var gateway: DiscordGateway
    var body: some View { LabeledContent("Discord", value: gateway.status) }
}
