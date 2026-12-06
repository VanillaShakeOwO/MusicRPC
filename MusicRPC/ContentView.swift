import SwiftUI
import UIKit
import MediaPlayer

struct ContentView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @StateObject private var tinter = ArtworkTinter()
    @State private var tab = 0
    @State private var discordToken: String = Keychain.get("discord.token") ?? ""
    @State private var githubToken: String = Keychain.get("github.token") ?? ""
    @State private var spicyKey: String = Keychain.get("spicy.key") ?? ""
    @State private var stamp = Date()

    var body: some View {
        TabView(selection: $tab) {
            LiveTab(settings: settings, engine: engine, tinter: tinter,
                    hasToken: !discordToken.trimmingCharacters(in: .whitespaces).isEmpty,
                    stamp: stamp, goToConnections: { tab = 3 })
                .tag(0)
                .tabItem { Label("Live", systemImage: "dot.radiowaves.left.and.right") }

            LyricsTab(settings: settings, engine: engine, tinter: tinter)
                .tag(1)
                .tabItem { Label("Lyrics", systemImage: "text.quote") }

            StyleTab(settings: settings, engine: engine, tinter: tinter,
                     githubToken: $githubToken, stamp: stamp)
                .tag(2)
                .tabItem { Label("Style", systemImage: "paintpalette") }

            ConnectionsTab(settings: settings, engine: engine, tinter: tinter,
                           discordToken: $discordToken, spicyKey: $spicyKey)
                .tag(3)
                .tabItem { Label("Connections", systemImage: "link") }
        }
        .tint(tinter.glow)
        .preferredColorScheme(.dark)
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .task(id: engine.coverURL ?? engine.currentTrack?.artworkURL) {
            await tinter.update(for: engine.coverURL ?? engine.currentTrack?.artworkURL)
        }
        .onChange(of: engine.currentTrack) { _ in stamp = Date() }
    }
}

// MARK: - Live

private struct LiveTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject var tinter: ArtworkTinter
    let hasToken: Bool
    let stamp: Date
    let goToConnections: () -> Void

    private var isLive: Bool { engine.running && engine.discordStatus == "Connected" }

    var body: some View {
        ZStack {
            StageBackground(glow: tinter.glow)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            OnAirDot(live: isLive)
                            Text(engine.discordStatus)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text(engine.running ? "Sharing your music" : "Not sharing yet")
                            .font(Theme.title(34))
                        Text(engine.running ? engine.statusMessage : "Start sharing to show what you're playing on Discord.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 12)

                    PresencePreviewCard(config: settings.config, track: engine.currentTrack, stamp: stamp, coverURL: engine.coverURL)

                    VStack(spacing: 12) {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            if engine.running { engine.stop() } else { engine.start() }
                        } label: {
                            Text(engine.running ? "Stop sharing" : "Start sharing")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 54)
                        }
                        .buttonStyle(PillButtonStyle(filled: !engine.running))

                        if !hasToken && !engine.running {
                            Button {
                                goToConnections()
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Add your Discord token to begin")
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                }
                                .font(.subheadline)
                            }
                        }
                    }

                    if !engine.artworkStatus.isEmpty {
                        Text(engine.artworkStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if settings.config.showSpotify, engine.running, engine.currentTrack == nil, !engine.spotifyStatus.isEmpty {
                        Text(engine.spotifyStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
        }
    }
}

// MARK: - Style

private struct StyleTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject var tinter: ArtworkTinter
    @Binding var githubToken: String
    let stamp: Date

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PresencePreviewCard(config: settings.config, track: engine.currentTrack, stamp: stamp, coverURL: engine.coverURL)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Activity name", text: $settings.config.activityName)
                    TextField("Line 1", text: $settings.config.details)
                    TextField("Line 2", text: $settings.config.state)
                    TextField("Cover hover text", text: $settings.config.largeText)
                    TextField("Idle text", text: $settings.config.idleText)
                } header: {
                    sectionTitle("Text")
                } footer: {
                    Text("Use {title}, {artist}, {album} and {app}. The preview above updates as you type.")
                }
                .listRowBackground(Theme.rowFill)

                Section {
                    Toggle("Show artwork", isOn: $settings.config.showArtwork)
                    Toggle("Show progress bar", isOn: $settings.config.showTimestamps)
                    Toggle("Show app badge", isOn: $settings.config.showSmallBadge)
                    if settings.config.showSmallBadge {
                        TextField("Badge text", text: $settings.config.smallBadgeText)
                    }
                } header: {
                    sectionTitle("Display")
                }
                .listRowBackground(Theme.rowFill)

                Section {
                    ForEach(RPCTheme.presets) { preset in
                        Button {
                            settings.config.activityName = preset.activityName
                            settings.config.details = preset.details
                            settings.config.state = preset.state
                            settings.config.largeText = preset.largeText
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name).foregroundStyle(Theme.ink)
                                Text("\(preset.details)  \(preset.state)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                } header: {
                    sectionTitle("Presets")
                } footer: {
                    Text("A preset replaces the four text fields above.")
                }
                .listRowBackground(Theme.rowFill)

                hostingSection

                animatedSection
            }
            .scrollContentBackground(.hidden)
            .background(StageBackground(glow: tinter.glow))
            .navigationTitle("Style")
        }
    }

    private var hostingSection: some View {
        Section {
            Toggle("Host covers missing from Apple Music", isOn: $settings.config.hostLocalCovers)
            TextField("GitHub repo (owner/repo)", text: $settings.config.githubRepo)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("GitHub token", text: $githubToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: githubToken) { newValue in
                    Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "github.token")
                }
            TextField("Branch", text: $settings.config.githubBranch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Folder", text: $settings.config.githubFolder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            sectionTitle("Cover hosting")
        } footer: {
            Text("Apple's catalog covers most songs. For local files, uploads and obscure releases, the app takes the cover from your music library and uploads it once per album to this GitHub repo so Discord can show it. The repo must be public, so those covers become public too. File names are hashes, not song names. Use a fine-grained token limited to the repo with Contents: read and write. Animated artwork uses the same repo.")
        }
        .listRowBackground(Theme.rowFill)
    }

    private var animatedSection: some View {
        Section {
            Toggle("Enable animated artwork", isOn: $settings.config.animatedArtworkEnabled)
            TextField("Animated artwork URL", text: $settings.config.animatedArtworkURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Clear URL", role: .destructive) {
                settings.config.animatedArtworkURL = ""
            }
            .disabled(settings.config.animatedArtworkURL.isEmpty)
            Toggle("Fall back to static artwork", isOn: $settings.config.animatedArtworkFallbackToStatic)
            Toggle("Auto-create from Apple Music motion artwork", isOn: $settings.config.motionAutoEnabled)
            if settings.config.motionAutoEnabled {
                TextField("Motion artwork API", text: $settings.config.motionAPIBase)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("For Apple Music or Spotify playback, the app searches Apple's motion-artwork catalog using the track's album and album artist, converts a match to a GIF on this phone (about 30 seconds; keep the app open), uploads it to your public GitHub repo, then uses it in Discord. Spotify supplies track details; Apple supplies the animated artwork. Use a fine-grained token limited to that repo with Contents: read and write. The static cover shows until the GIF is ready. Not every album has motion artwork.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Forget auto-created artwork", role: .destructive) {
                    engine.clearMotionCache()
                }
            }
        } header: {
            sectionTitle("Animated artwork")
        } footer: {
            Text("The URL must point to an animated GIF, WebP or AVIF over HTTPS. {title}, {artist} and {album} are replaced with the current song (URL-encoded), for example https://example.com/artwork/{artist}/{album}.gif. Needs your Discord Application ID.")
        }
        .listRowBackground(Theme.rowFill)
    }
}

// MARK: - Connections

private struct ConnectionsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject var tinter: ArtworkTinter
    @Binding var discordToken: String
    @Binding var spicyKey: String

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Discord token", text: $discordToken)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: discordToken) { newValue in
                            Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                        }
                    TextField("Application ID", text: $settings.config.applicationID)
                        .keyboardType(.numberPad)
                    Picker("Presence status", selection: $settings.config.status) {
                        Text("Online").tag("online")
                        Text("Idle").tag("idle")
                        Text("Do Not Disturb").tag("dnd")
                        Text("Invisible").tag("invisible")
                    }
                } header: {
                    sectionTitle("Discord")
                } footer: {
                    Text("The token is stored in this phone's Keychain. Using a user token can get an account flagged, so consider an alternate account. Album artwork needs the Application ID of a free app from the Discord developer portal. Stop and start sharing after changing the token.")
                }
                .listRowBackground(Theme.rowFill)

                Section {
                    Toggle("Share presence", isOn: $settings.config.enabled)
                    Toggle("Apple Music", isOn: $settings.config.showAppleMusic)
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
                    Toggle("Spotify", isOn: $settings.config.showSpotify)
                    if settings.config.showSpotify {
                        TextField("Spotify Client ID", text: $settings.config.spotifyClientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SpotifyRow(auth: engine.spotify, clientID: settings.config.spotifyClientID)
                        if !engine.spotifyStatus.isEmpty {
                            Text(engine.spotifyStatus)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    sectionTitle("Music sources")
                } footer: {
                    Text("Apple Music is read from the Music app. Spotify needs a Client ID from your Spotify developer app, with musicrpc://spotify added as a redirect URI, and your Spotify account listed under Users and Access there. If your Spotify is linked to Discord, Discord also shows its own Spotify status; to show only this card, turn off \"Display Spotify as your status\" in Discord under Settings, Connections, Spotify.")
                }
                .listRowBackground(Theme.rowFill)

                Section {
                    SecureField("Spicy Lyrics client key", text: $spicyKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: spicyKey) { newValue in
                            Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "spicy.key")
                        }
                    if spicyKey.trimmingCharacters(in: .whitespaces).hasPrefix("sl_sk_") {
                        Text("That looks like a secret key. Only a client key can be used here.")
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                } header: {
                    sectionTitle("Lyrics sources")
                } footer: {
                    Text("Free LRCLIB lyrics are always the fallback. Spicy Lyrics is not active yet: it needs the API details from its documentation. The key is stored in the Keychain for when it is.")
                }
                .listRowBackground(Theme.rowFill)
            }
            .scrollContentBackground(.hidden)
            .background(StageBackground(glow: tinter.glow))
            .navigationTitle("Connections")
        }
    }
}

// MARK: - Shared

private func sectionTitle(_ text: String) -> some View {
    Text(text).textCase(nil)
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
