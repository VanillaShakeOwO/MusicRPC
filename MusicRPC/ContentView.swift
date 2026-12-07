import SwiftUI
import UIKit
import MediaPlayer

struct ContentView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @StateObject private var lyrics = LyricsSession()
    @State private var tab = 0
    @State private var stamp = Date()
    @State private var discordToken: String = Keychain.get("discord.token") ?? ""
    @State private var githubToken: String = Keychain.get("github.token") ?? ""
    @State private var spicyKey: String = Keychain.get("spicy.key") ?? ""

    var body: some View {
        TabView(selection: $tab) {
            NowPlayingScreen(settings: settings, engine: engine, stamp: stamp,
                             hasToken: !discordToken.trimmingCharacters(in: .whitespaces).isEmpty,
                             openSettings: { tab = 2 })
                .tabItem { Label("Now Playing", systemImage: "music.note") }
                .tag(0)

            LyricsScreen(settings: settings, engine: engine, session: lyrics)
                .tabItem { Label("Lyrics", systemImage: "quote.bubble") }
                .tag(1)

            SettingsScreen(settings: settings, engine: engine, stamp: stamp,
                           discordToken: $discordToken, githubToken: $githubToken, spicyKey: $spicyKey)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(2)
        }
        .tint(Brand.blurple)
        .onChange(of: engine.currentTrack) { _ in stamp = Date() }
    }
}

// MARK: - Now Playing

private struct NowPlayingScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date
    let hasToken: Bool
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var track: Track? { engine.currentTrack }
    private var cover: URL? { engine.coverURL ?? track?.artworkURL }
    private var live: Bool { engine.running && engine.discordStatus == "Connected" }

    private var statusText: String {
        if live { return "Sharing to Discord" }
        return engine.running ? engine.discordStatus : "Not sharing"
    }

    private var statusColor: Color {
        if live { return .green }
        return engine.running ? .orange : .gray
    }

    private var title: String {
        if let t = track { return t.title }
        return engine.running ? "Nothing Playing" : "Not Sharing"
    }

    private var subtitle: String {
        if let t = track {
            let album = t.album.hasPrefix("Unknown") ? "" : " · " + t.album
            return t.artist + album + (t.isPlaying ? "" : " · Paused")
        }
        return engine.running ? "Play something in Apple Music or Spotify." : "Start sharing to show what you're playing on Discord."
    }

    var body: some View {
        ZStack {
            BlurredCover(url: cover, dim: 0.5)
            ScrollView {
                VStack(spacing: 20) {
                    ArtworkView(url: cover)
                        .frame(maxWidth: 300)
                        .padding(.top, 20)

                    VStack(spacing: 4) {
                        Text(title)
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(subtitle)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }

                    if let t = track, t.durationMs > 0 {
                        PlaybackBar(track: t, stamp: stamp, live: t.isPlaying)
                    }

                    HStack(spacing: 8) {
                        Circle().fill(statusColor).frame(width: 8, height: 8)
                        Text(statusText).font(.subheadline).foregroundStyle(.secondary)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        if engine.running { engine.stop() } else { engine.start() }
                    } label: {
                        Text(engine.running ? "Stop Sharing" : "Start Sharing")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(engine.running ? Color(.systemRed) : Brand.blurple)

                    if !hasToken && !engine.running {
                        Button("Add your Discord token in Settings", action: openSettings)
                            .font(.subheadline)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Discord Preview")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        PresencePreviewCard(config: settings.config, track: track, stamp: stamp, coverURL: engine.coverURL)
                    }
                    .padding(.top, 4)

                    VStack(alignment: .leading, spacing: 6) {
                        if !engine.artworkStatus.isEmpty {
                            Text(engine.artworkStatus).font(.footnote).foregroundStyle(.secondary)
                        }
                        if settings.config.showSpotify, engine.running, !engine.spotifyStatus.isEmpty {
                            Text(engine.spotifyStatus).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        // Light text over the blurred cover; with no cover the screen follows the system appearance.
        .environment(\.colorScheme, cover != nil ? .dark : scheme)
    }
}

// MARK: - Settings

private struct SettingsScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date
    @Binding var discordToken: String
    @Binding var githubToken: String
    @Binding var spicyKey: String

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        AccountPage(settings: settings, discordToken: $discordToken)
                    } label: {
                        SettingsLabel(title: "Discord Account", symbol: "person.crop.circle.fill", color: Brand.blurple)
                    }
                    NavigationLink {
                        SourcesPage(settings: settings, engine: engine)
                    } label: {
                        SettingsLabel(title: "Music Sources", symbol: "music.note.list", color: .green)
                    }
                }

                Section("Presence") {
                    NavigationLink {
                        PresenceTextPage(settings: settings, engine: engine, stamp: stamp)
                    } label: {
                        SettingsLabel(title: "Text", symbol: "text.alignleft", color: .orange)
                    }
                    NavigationLink {
                        DisplayPage(settings: settings, engine: engine, stamp: stamp)
                    } label: {
                        SettingsLabel(title: "Display", symbol: "rectangle.on.rectangle", color: .indigo)
                    }
                }

                Section("Artwork") {
                    NavigationLink {
                        AnimatedArtworkPage(settings: settings, engine: engine)
                    } label: {
                        SettingsLabel(title: "Animated Artwork", symbol: "sparkles", color: .pink)
                    }
                    NavigationLink {
                        CoverHostingPage(settings: settings, githubToken: $githubToken)
                    } label: {
                        SettingsLabel(title: "Cover Hosting", symbol: "icloud.and.arrow.up.fill", color: .teal)
                    }
                }

                Section("Lyrics") {
                    NavigationLink {
                        LyricsAppearanceForm(settings: settings)
                            .navigationTitle("Appearance")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        SettingsLabel(title: "Appearance", symbol: "textformat.size", color: .purple)
                    }
                    NavigationLink {
                        LyricsSourcesPage(spicyKey: $spicyKey)
                    } label: {
                        SettingsLabel(title: "Sources", symbol: "text.quote", color: .gray)
                    }
                }
            }
            .navigationTitle("Settings")
        }
    }
}

private struct AccountPage: View {
    @ObservedObject var settings: SettingsStore
    @Binding var discordToken: String

    var body: some View {
        Form {
            Section {
                TextRow(title: "Token", text: $discordToken, placeholder: "Required", secure: true)
                    .onChange(of: discordToken) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                    }
                TextRow(title: "Application ID", text: $settings.config.applicationID,
                        placeholder: "For artwork", keyboard: .numberPad)
                Picker("Status", selection: $settings.config.status) {
                    Text("Online").tag("online")
                    Text("Idle").tag("idle")
                    Text("Do Not Disturb").tag("dnd")
                    Text("Invisible").tag("invisible")
                }
            } footer: {
                Text("The token is stored in this phone's Keychain. Using a user token can get an account flagged, so consider an alternate account. Album artwork needs the Application ID of a free app from the Discord developer portal. Stop and start sharing after changing the token.")
            }
        }
        .navigationTitle("Discord Account")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SourcesPage: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine

    var body: some View {
        Form {
            Section {
                Toggle("Share Presence", isOn: $settings.config.enabled)
                Toggle("Apple Music", isOn: $settings.config.showAppleMusic)
                    .onChange(of: settings.config.showAppleMusic) { on in
                        if on {
                            Task {
                                await withCheckedContinuation { continuation in
                                    MPMediaLibrary.requestAuthorization { _ in continuation.resume() }
                                }
                            }
                        }
                    }
                Toggle("Spotify", isOn: $settings.config.showSpotify)
            } footer: {
                Text("Apple Music is read from the Music app.")
            }

            if settings.config.showSpotify {
                Section {
                    SpotifyRow(auth: engine.spotify, clientID: AppDefaults.spotifyClientID)
                    if !engine.spotifyStatus.isEmpty {
                        Text(engine.spotifyStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Spotify")
                } footer: {
                    Text("Spotify needs musicrpc://spotify added as a redirect URI in its developer app, and your account listed under Users and Access there. If your Spotify is linked to Discord, Discord also shows its own Spotify status. To show only this card, turn off \"Display Spotify as your status\" in Discord under Settings, Connections, Spotify.")
                }
            }
        }
        .navigationTitle("Music Sources")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PresenceTextPage: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date

    var body: some View {
        Form {
            Section {
                PresencePreviewCard(config: settings.config, track: engine.currentTrack, stamp: stamp, coverURL: engine.coverURL)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                TextRow(title: "Activity Name", text: $settings.config.activityName, placeholder: "{artist}")
                TextRow(title: "Line 1", text: $settings.config.details, placeholder: "{title}")
                TextRow(title: "Line 2", text: $settings.config.state, placeholder: "{artist}")
                TextRow(title: "Cover Hover Text", text: $settings.config.largeText, placeholder: "{album}")
            } footer: {
                Text("Use {title}, {artist}, {album} and {app}. The activity name is the text Discord shows next to \"Listening to\" in the member list and DM list, so it shows the artist by default.")
            }

            Section {
                TextRow(title: "Paused Label", text: $settings.config.pausedLabel, placeholder: "Paused")
                TextRow(title: "Idle Text", text: $settings.config.idleText, placeholder: "Nothing playing")
            } footer: {
                Text("The paused label is added to line 2 while a song is paused.")
            }
        }
        .navigationTitle("Text")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DisplayPage: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date

    var body: some View {
        Form {
            Section {
                PresencePreviewCard(config: settings.config, track: engine.currentTrack, stamp: stamp, coverURL: engine.coverURL)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                Toggle("Show Artwork", isOn: $settings.config.showArtwork)
                Toggle("Show Progress Bar", isOn: $settings.config.showTimestamps)
                Toggle("Show App Badge", isOn: $settings.config.showSmallBadge)
                if settings.config.showSmallBadge {
                    TextRow(title: "Badge Text", text: $settings.config.smallBadgeText, placeholder: "{app}")
                }
            } footer: {
                Text("The app badge is the small Apple Music or Spotify icon on the cover.")
            }
        }
        .navigationTitle("Display")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AnimatedArtworkPage: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine

    var body: some View {
        Form {
            Section {
                Toggle("Animated Artwork", isOn: $settings.config.animatedArtworkEnabled)
                TextRow(title: "URL", text: $settings.config.animatedArtworkURL, placeholder: "https://", keyboard: .URL)
                Button("Clear URL", role: .destructive) { settings.config.animatedArtworkURL = "" }
                    .disabled(settings.config.animatedArtworkURL.isEmpty)
                Toggle("Fall Back to Static Artwork", isOn: $settings.config.animatedArtworkFallbackToStatic)
            } footer: {
                Text("The URL must point to an animated GIF, WebP or AVIF over HTTPS. {title}, {artist} and {album} are replaced with the current song, for example https://example.com/artwork/{artist}/{album}.gif. Needs your Discord Application ID.")
            }

            Section {
                Toggle("Create from Apple Music", isOn: $settings.config.motionAutoEnabled)
                if settings.config.motionAutoEnabled {
                    TextRow(title: "Service", text: $settings.config.motionAPIBase, placeholder: "https://", keyboard: .URL)
                    Button("Forget Created Artwork", role: .destructive) { engine.clearMotionCache() }
                }
            } footer: {
                Text("Finds Apple's motion artwork for the album, converts it to a GIF on this phone and hosts it in your GitHub repository. Works with Apple Music or Spotify playback. Not every album has motion artwork, and a conversion takes about 30 seconds, so keep the app open.")
            }
        }
        .navigationTitle("Animated Artwork")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CoverHostingPage: View {
    @ObservedObject var settings: SettingsStore
    @Binding var githubToken: String

    var body: some View {
        Form {
            Section {
                Toggle("Host Missing Covers", isOn: $settings.config.hostLocalCovers)
            } footer: {
                Text("Apple's catalog covers most songs. For local files, uploads and obscure releases, the cover is taken from your music library and uploaded once per album.")
            }

            Section {
                LabeledContent("Repository") {
                    HStack(spacing: 6) {
                        Text("VanillaShakeOwO/MusicRPC").foregroundStyle(.secondary)
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                    }
                }
                TextRow(title: "Token", text: $githubToken, placeholder: "Required", secure: true)
                    .onChange(of: githubToken) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "github.token")
                    }
                TextRow(title: "Branch", text: $settings.config.githubBranch, placeholder: "main")
                TextRow(title: "Folder", text: $settings.config.githubFolder, placeholder: "artwork")
            } footer: {
                Text("Images are uploaded to this public repository so Discord can fetch them. File names are hashes, not song names. Use a fine-grained token limited to the repository, with Contents set to read and write.")
            }
        }
        .navigationTitle("Cover Hosting")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LyricsSourcesPage: View {
    @Binding var spicyKey: String

    var body: some View {
        Form {
            Section {
                TextRow(title: "Spicy Lyrics Key", text: $spicyKey, placeholder: "Client key", secure: true)
                    .onChange(of: spicyKey) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "spicy.key")
                    }
                if spicyKey.trimmingCharacters(in: .whitespaces).hasPrefix("sl_sk_") {
                    Text("That looks like a secret key. Only a client key can be used here.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("Free LRCLIB lyrics are always the fallback. Spicy Lyrics is not active yet: it needs the API details from its documentation. The key is stored in the Keychain for when it is.")
            }
        }
        .navigationTitle("Lyrics Sources")
        .navigationBarTitleDisplayMode(.inline)
    }
}
