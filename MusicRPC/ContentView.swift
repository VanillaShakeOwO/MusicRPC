import SwiftUI

struct ContentView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var engine: RPCEngine
    @State private var tokenInput = ""

    var body: some View {
        NavigationView {
            ZStack {
                LinearGradient(
                    colors: [Color.indigo.opacity(0.12), Color.purple.opacity(0.04), Color.black.opacity(0.8)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                Form {
                    // MARK: - Status & Live Card Section
                    Section {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(engine.running ? Color.green : Color.red)
                                .frame(width: 10, height: 10)
                                .shadow(color: engine.running ? Color.green.opacity(0.5) : Color.clear, radius: 4)
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text(engine.running ? "Broadcasting Live" : "Disconnected")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Text(engine.track?.source.rawValue ?? "Idle state")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()

                            Button(action: {
                                engine.running ? engine.stop() : engine.start()
                            }) {
                                Text(engine.running ? "Stop" : "Start")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(engine.running ? Color.red.opacity(0.85) : Color.accentColor)
                                    .clipShape(Capsule())
                                    .shadow(color: (engine.running ? Color.red : Color.accentColor).opacity(0.3), radius: 5, y: 2)
                            }
                        }
                        .padding(.vertical, 4)

                        // Live Track Preview Banner
                        if let t = engine.track {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.accentColor.opacity(0.2))
                                    .frame(width: 44, height: 44)
                                    .overlay(Image(systemName: "waveform").foregroundColor(.accentColor))
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                        .lineLimit(1)
                                    Text("\(t.artist) – \(t.album)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        } else {
                            HStack {
                                Image(systemName: "music.note")
                                    .foregroundColor(.secondary)
                                Text("Nothing playing right now")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Connection Status")
                    }

                    // MARK: - Discord Credentials & Gateway
                    Section("Discord Configuration") {
                        StatusRow(gateway: engine.gateway)
                        
                        SecureField("Account token", text: $tokenInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        
                        Button("Save token") {
                            Keychain.set(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                            tokenInput = ""
                        }
                        
                        TextField("Application ID (for album art)", text: $settings.config.applicationID)
                            .keyboardType(.numberPad)
                        
                        Picker("Status", selection: $settings.config.status) {
                            Text("Online").tag("online")
                            Text("Idle").tag("idle")
                            Text("Do Not Disturb").tag("dnd")
                        }
                    }

                    // MARK: - Sources
                    Section("Media Sources") {
                        Toggle("Show presence", isOn: $settings.config.enabled)
                        
                        Toggle("Apple Music", isOn: $settings.config.showAppleMusic)
                            .onChange(of: settings.config.showAppleMusic) { on in
                                import MediaPlayer

// Inside your permission request call:
if on {
    Task {
        await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { status in
                continuation.resume()
            }
        }
    }
}

                            }
                        
                        Toggle("Spotify", isOn: $settings.config.showSpotify)
                        
                        if settings.config.showSpotify {
                            TextField("Spotify Client ID", text: $settings.config.spotifyClientID)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            
                            if engine.spotify.loggedIn {
                                Button("Log out of Spotify", role: .destructive) { engine.spotify.logout() }
                            } else {
                                Button("Log in to Spotify") {
                                    Task { await engine.spotify.login(clientID: settings.config.spotifyClientID) }
                                }
                            }
                        }
                    }

                    // MARK: - Theme Presets Picker
                    Section("Theme Presets") {
                        Picker("Quick Theme", selection: Binding(
                            get: { settings.config.activityName },
                            set: { newName in
                                if let match = RPCTheme.presets.first(where: { $0.activityName == newName }) {
                                    settings.config.activityName = match.activityName
                                    settings.config.details = match.details
                                    settings.config.state = match.state
                                    settings.config.largeText = match.largeText
                                }
                            }
                        )) {
                            ForEach(RPCTheme.presets, id: \.activityName) { theme in
                                Text(theme.name).tag(theme.activityName)
                            }
                        }
                    }

                    // MARK: - Customization Templates
                    Section(header: Text("Customize Templates"), footer: Text("Placeholders: {title} {artist} {album} {app}")) {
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
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Music RPC")
        }
    }
}

// MARK: - Helper Views
struct StatusRow: View {
    @ObservedObject var gateway: DiscordGateway
    var body: some View { 
        LabeledContent("Discord", value: gateway.status) 
    }
}
