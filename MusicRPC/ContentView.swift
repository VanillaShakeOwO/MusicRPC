import SwiftUI
import MediaPlayer

struct ContentView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @State private var discordToken: String = Keychain.get("discord.token") ?? ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Discord Connection")) {
                    SecureField("Discord User Token", text: $discordToken)
                        .textContentType(.password)
                        .onChange(of: discordToken) { newValue in
                            Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                        }
                    
                    HStack {
                        Text("RPC Status")
                        Spacer()
                        Circle()
                            .fill(engine.running ? Color.green : Color.red)
                            .frame(width: 10, height: 10)
                        Text(engine.running ? "Running" : "Stopped")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Discord")
                        Spacer()
                        Text(engine.discordStatus).foregroundColor(.secondary)
                    }
                    Text(engine.statusMessage).font(.footnote).foregroundColor(.secondary)

                    Button(action: {
                        if engine.running {
                            engine.stop()
                        } else {
                            engine.start()
                        }
                    }) {
                        Text(engine.running ? "Stop Rich Presence" : "Start Rich Presence")
                            .frame(maxWidth: .infinity, alignment: .center)
                            .foregroundColor(engine.running ? .red : .accentColor)
                    }
                }

                Section(header: Text("Music Sources")) {
                    Toggle("Enable Rich Presence", isOn: $settings.config.enabled)
                    
                    Toggle("Show Apple Music", isOn: $settings.config.showAppleMusic)
                        .onChange(of: settings.config.showAppleMusic) { on in
                            if on {
                                Task {
                                    await withCheckedContinuation { continuation in
                                        MPMediaLibrary.requestAuthorization { _ in
                                            continuation.resume()
                                        }
                                    }
                                }
                            }
                        }
                    
                    Toggle("Show Spotify", isOn: $settings.config.showSpotify)
                    if settings.config.showSpotify {
                        TextField("Spotify Client ID", text: $settings.config.spotifyClientID)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        SpotifyRow(auth: engine.spotify, clientID: settings.config.spotifyClientID)
                    }
                }

                Section(header: Text("Discord Application")) {
                    TextField("Discord Application ID", text: $settings.config.applicationID)
                        .keyboardType(.numberPad)
                    
                    Picker("Presence Status", selection: $settings.config.status) {
                        Text("Online").tag("online")
                        Text("Idle").tag("idle")
                        Text("Do Not Disturb").tag("dnd")
                        Text("Invisible").tag("invisible")
                    }
                }

                Section(header: Text("Templates & Customization")) {
                    TextField("Activity Name", text: $settings.config.activityName)
                    TextField("Details Template", text: $settings.config.details)
                    TextField("State Template", text: $settings.config.state)
                    TextField("Large Image Text", text: $settings.config.largeText)
                    TextField("Idle Text", text: $settings.config.idleText)
                }

                Section(header: Text("Display Options")) {
                    Toggle("Show Artwork", isOn: $settings.config.showArtwork)
                    Toggle("Show Timestamps", isOn: $settings.config.showTimestamps)
                    Toggle("Show Small App Badge", isOn: $settings.config.showSmallBadge)
                    if settings.config.showSmallBadge {
                        TextField("Small Badge Text", text: $settings.config.smallBadgeText)
                    }
                }

                Section(
                    header: Text("Animated Album Artwork"),
                    footer: Text("The URL must point to an animated GIF, WebP or AVIF served over HTTPS. {title}, {artist} and {album} are replaced with the current song (URL-encoded). Example: https://example.com/artwork/{artist}/{album}.gif\n\nRequires a Discord Application ID. Apple Music's own Motion Artwork cannot be read through public iOS APIs, so you supply the URL.")
                ) {
                    Toggle("Enable Animated Artwork", isOn: $settings.config.animatedArtworkEnabled)
                    TextField("Animated Artwork URL", text: $settings.config.animatedArtworkURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Clear URL", role: .destructive) {
                        settings.config.animatedArtworkURL = ""
                    }
                    .disabled(settings.config.animatedArtworkURL.isEmpty)
                    Toggle("Fall Back to Static Artwork", isOn: $settings.config.animatedArtworkFallbackToStatic)
                    if !engine.artworkStatus.isEmpty {
                        Text(engine.artworkStatus).font(.footnote).foregroundColor(.secondary)
                    }
                }

                Section(header: Text("Theme Presets")) {
                    ForEach(RPCTheme.presets) { theme in
                        Button(theme.name) {
                            settings.config.activityName = theme.activityName
                            settings.config.details = theme.details
                            settings.config.state = theme.state
                            settings.config.largeText = theme.largeText
                        }
                    }
                }
            }
            .navigationTitle("Music RPC")
        }
    }
}

struct SpotifyRow: View {
    @ObservedObject var auth: SpotifyAuth
    let clientID: String

    var body: some View {
        if auth.loggedIn {
            Button("Log out of Spotify", role: .destructive) { auth.logout() }
        } else {
            Button("Log in to Spotify") { Task { await auth.login(clientID: clientID) } }
                .disabled(clientID.isEmpty)
        }
        if let e = auth.lastError { Text(e).font(.footnote).foregroundColor(.red) }
    }
}
