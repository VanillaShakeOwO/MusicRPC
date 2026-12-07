import SwiftUI
import UIKit
import MediaPlayer

struct ContentView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @StateObject private var tinter = ArtworkTinter()
    @StateObject private var lyrics = LyricsSession()
    @State private var tab = 0
    @State private var stamp = Date()
    @State private var showLyricsLook = false
    @State private var discordToken: String = Keychain.get("discord.token") ?? ""
    @State private var githubToken: String = Keychain.get("github.token") ?? ""
    @State private var spicyKey: String = Keychain.get("spicy.key") ?? ""

    var body: some View {
        let palette = tinter.palette
        ZStack {
            Backdrop()
            VStack(spacing: 0) {
                Group {
                    switch tab {
                    case 0:
                        LiveScreen(settings: settings, engine: engine, stamp: stamp,
                                   hasToken: !discordToken.trimmingCharacters(in: .whitespaces).isEmpty,
                                   goToSetup: { tab = 3 })
                    case 1:
                        LyricsScreen(settings: settings, engine: engine, session: lyrics, showLook: $showLyricsLook)
                    case 2:
                        StyleScreen(settings: settings, engine: engine, stamp: stamp,
                                    githubToken: $githubToken, showLyricsLook: $showLyricsLook)
                    default:
                        SetupScreen(settings: settings, engine: engine,
                                    discordToken: $discordToken, spicyKey: $spicyKey)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                TabBar(selection: $tab, items: ["Live", "Lyrics", "Style", "Setup"])
            }
        }
        .environment(\.palette, palette)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .sheet(isPresented: $showLyricsLook) {
            LyricsLookSheet(settings: settings)
                .environment(\.palette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .task(id: engine.coverURL ?? engine.currentTrack?.artworkURL) {
            await tinter.update(for: engine.coverURL ?? engine.currentTrack?.artworkURL)
        }
        .onChange(of: engine.currentTrack) { _ in stamp = Date() }
    }
}

// MARK: - Shared scaffolding

private struct ScreenScroll<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(title)
                    .font(Face.display(44))
                    .foregroundStyle(p.fg)
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }
}

// MARK: - Live

private struct LiveScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date
    let hasToken: Bool
    let goToSetup: () -> Void
    @Environment(\.palette) private var p

    private var track: Track? { engine.currentTrack }
    private var live: Bool { engine.running && engine.discordStatus == "Connected" }

    private var statusLine: String {
        if live { return "on air · connected" }
        return engine.running ? engine.discordStatus.lowercased() : "off air"
    }

    private var headline: String {
        if let t = track { return t.title }
        return engine.running ? "Nothing playing" : "Off air"
    }

    private var subline: String {
        if let t = track {
            return t.artist + (t.album.hasPrefix("Unknown") ? "" : " · " + t.album) + (t.isPlaying ? "" : " · paused")
        }
        return engine.running ? "Play something in Apple Music or Spotify." : "Start sharing to show what you're playing on Discord."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    OnAirLamp(live: live)
                    Text(statusLine).font(Face.mono(12)).foregroundStyle(p.muted)
                    Spacer()
                    EqualizerBars(playing: track?.isPlaying == true, color: p.fg)
                        .opacity(track?.isPlaying == true ? 1 : 0)
                }

                VinylHero(coverURL: engine.coverURL ?? track?.artworkURL, playing: track?.isPlaying == true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(Face.display(42))
                        .foregroundStyle(p.fg)
                        .lineLimit(2)
                        .minimumScaleFactor(0.55)
                    Text(subline)
                        .font(.system(size: 16))
                        .foregroundStyle(p.muted)
                        .lineLimit(2)
                }

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    if engine.running { engine.stop() } else { engine.start() }
                } label: {
                    Text(engine.running ? "Stop sharing" : "Start sharing")
                        .font(Face.display(28))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                .buttonStyle(HardButtonStyle(fill: engine.running ? p.bg : p.accent,
                                             textColor: engine.running ? p.fg : Color.white,
                                             shadow: p.fg, outline: p.fg))
                .padding(.trailing, 5)
                .padding(.bottom, 5)

                if !hasToken && !engine.running {
                    Button(action: goToSetup) {
                        Text("Add your Discord token in Setup to begin")
                            .font(Face.mono(13))
                            .foregroundStyle(p.fg)
                            .underline()
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("how it looks on discord").font(Face.mono(12)).foregroundStyle(p.muted)
                    PresencePreviewCard(config: settings.config, track: track, stamp: stamp, coverURL: engine.coverURL)
                }
                .padding(.top, 4)

                VStack(alignment: .leading, spacing: 6) {
                    if !engine.artworkStatus.isEmpty {
                        Text(engine.artworkStatus).font(Face.mono(11)).foregroundStyle(p.muted)
                    }
                    if settings.config.showSpotify, engine.running, !engine.spotifyStatus.isEmpty {
                        Text(engine.spotifyStatus).font(Face.mono(11)).foregroundStyle(p.muted)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }
}

// MARK: - Style

private struct StyleScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    let stamp: Date
    @Binding var githubToken: String
    @Binding var showLyricsLook: Bool

    var body: some View {
        ScreenScroll(title: "Style") {
            PresencePreviewCard(config: settings.config, track: engine.currentTrack, stamp: stamp, coverURL: engine.coverURL)

            Panel(title: "what discord shows",
                  note: "Use {title}, {artist}, {album} and {app}. The activity name is the text Discord shows next to \"Listening to\" in the member list and DM list, so it shows the artist by default.") {
                FieldRow(title: "activity name", text: $settings.config.activityName, placeholder: "{artist}")
                FieldRow(title: "line 1", text: $settings.config.details, placeholder: "{title}")
                FieldRow(title: "line 2", text: $settings.config.state, placeholder: "{artist}")
                FieldRow(title: "cover hover text", text: $settings.config.largeText, placeholder: "{album}")
                FieldRow(title: "added to line 2 while paused", text: $settings.config.pausedLabel, placeholder: "Paused")
                FieldRow(title: "shown here when nothing is playing", text: $settings.config.idleText, placeholder: "Nothing playing")
            }

            Panel(title: "display") {
                ToggleRow(title: "Show artwork", isOn: $settings.config.showArtwork)
                ToggleRow(title: "Show progress bar", isOn: $settings.config.showTimestamps)
                ToggleRow(title: "Show app badge", detail: "The small Apple Music or Spotify icon on the cover",
                          isOn: $settings.config.showSmallBadge)
                if settings.config.showSmallBadge {
                    FieldRow(title: "badge text", text: $settings.config.smallBadgeText, placeholder: "{app}")
                }
            }

            Panel(title: "lyrics") {
                ActionRow(title: "Change how lyrics look") { showLyricsLook = true }
            }

            Panel(title: "animated artwork",
                  note: "The URL must point to an animated GIF, WebP or AVIF over HTTPS. {title}, {artist} and {album} are replaced with the current song, for example https://example.com/artwork/{artist}/{album}.gif. Needs your Discord Application ID.") {
                ToggleRow(title: "Enable animated artwork", isOn: $settings.config.animatedArtworkEnabled)
                FieldRow(title: "animated artwork url", text: $settings.config.animatedArtworkURL,
                         placeholder: "https://", keyboard: .URL)
                ActionRow(title: "Clear URL", destructive: true,
                          disabled: settings.config.animatedArtworkURL.isEmpty) {
                    settings.config.animatedArtworkURL = ""
                }
                ToggleRow(title: "Fall back to static artwork", isOn: $settings.config.animatedArtworkFallbackToStatic)
                ToggleRow(title: "Auto-create from Apple Music motion artwork",
                          detail: "Works with Apple Music or Spotify playback. Not every album has motion artwork.",
                          isOn: $settings.config.motionAutoEnabled)
                if settings.config.motionAutoEnabled {
                    FieldRow(title: "motion artwork api", text: $settings.config.motionAPIBase,
                             placeholder: "https://", keyboard: .URL)
                    ActionRow(title: "Forget auto-created artwork", destructive: true) {
                        engine.clearMotionCache()
                    }
                }
            }

            Panel(title: "cover hosting",
                  note: "Apple's catalog covers most songs. For local files, uploads and obscure releases, and for animated artwork, the app uploads the image once per album to this public GitHub repository so Discord can fetch it. File names are hashes, not song names. Use a fine-grained token limited to the repository, with Contents: read and write. Converting a motion cover takes about 30 seconds; keep the app open.") {
                ToggleRow(title: "Host covers missing from Apple Music", isOn: $settings.config.hostLocalCovers)
                FixedRow(title: "github repository", value: "VanillaShakeOwO/MusicRPC")
                FieldRow(title: "github token", text: $githubToken, placeholder: "github_pat_…", secure: true)
                    .onChange(of: githubToken) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "github.token")
                    }
                FieldRow(title: "branch", text: $settings.config.githubBranch, placeholder: "main")
                FieldRow(title: "folder", text: $settings.config.githubFolder, placeholder: "artwork")
            }
        }
    }
}

// MARK: - Setup

private struct SetupScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @Binding var discordToken: String
    @Binding var spicyKey: String
    @Environment(\.palette) private var p

    var body: some View {
        ScreenScroll(title: "Setup") {
            Panel(title: "discord",
                  note: "The token is stored in this phone's Keychain. Using a user token can get an account flagged, so consider an alternate account. Album artwork needs the Application ID of a free app from the Discord developer portal. Stop and start sharing after changing the token.") {
                FieldRow(title: "discord token", text: $discordToken, placeholder: "paste your token", secure: true)
                    .onChange(of: discordToken) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "\"", with: ""), for: "discord.token")
                    }
                FieldRow(title: "application id", text: $settings.config.applicationID,
                         placeholder: "numbers only", keyboard: .numberPad)
                PanelRow {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("presence status").font(Face.mono(11)).foregroundStyle(p.muted)
                        Picker("Presence status", selection: $settings.config.status) {
                            Text("Online").tag("online")
                            Text("Idle").tag("idle")
                            Text("Busy").tag("dnd")
                            Text("Invisible").tag("invisible")
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }

            Panel(title: "music sources",
                  note: "Apple Music is read from the Music app. Spotify needs musicrpc://spotify added as a redirect URI in its developer app, and your account listed under Users and Access there. If your Spotify is linked to Discord, Discord also shows its own Spotify status; to show only this card, turn off \"Display Spotify as your status\" in Discord under Settings, Connections, Spotify.") {
                ToggleRow(title: "Share presence", isOn: $settings.config.enabled)
                ToggleRow(title: "Apple Music", isOn: $settings.config.showAppleMusic)
                    .onChange(of: settings.config.showAppleMusic) { on in
                        if on {
                            Task {
                                await withCheckedContinuation { continuation in
                                    MPMediaLibrary.requestAuthorization { _ in continuation.resume() }
                                }
                            }
                        }
                    }
                ToggleRow(title: "Spotify", isOn: $settings.config.showSpotify)
                if settings.config.showSpotify {
                    SpotifyRow(auth: engine.spotify, clientID: AppDefaults.spotifyClientID)
                    if !engine.spotifyStatus.isEmpty {
                        PanelRow {
                            Text(engine.spotifyStatus).font(Face.mono(11)).foregroundStyle(p.muted)
                        }
                    }
                }
            }

            Panel(title: "lyrics sources",
                  note: "Free LRCLIB lyrics are always the fallback. Spicy Lyrics is not active yet: it needs the API details from its documentation. The key is stored in the Keychain for when it is.") {
                FieldRow(title: "spicy lyrics client key", text: $spicyKey, placeholder: "client key", secure: true)
                    .onChange(of: spicyKey) { newValue in
                        Keychain.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: "spicy.key")
                    }
                if spicyKey.trimmingCharacters(in: .whitespaces).hasPrefix("sl_sk_") {
                    PanelRow {
                        Text("That looks like a secret key. Only a client key can be used here.")
                            .font(.footnote).foregroundStyle(p.accent)
                    }
                }
            }
        }
    }
}

struct SpotifyRow: View {
    @ObservedObject var auth: SpotifyAuth
    let clientID: String
    @Environment(\.palette) private var p

    var body: some View {
        VStack(spacing: 0) {
            if auth.loggedIn {
                ActionRow(title: "Log out of Spotify", destructive: true) { auth.logout() }
            } else {
                ActionRow(title: "Log in to Spotify") { Task { await auth.login(clientID: clientID) } }
            }
            if let e = auth.lastError {
                PanelRow { Text(e).font(.footnote).foregroundStyle(p.accent) }
            }
        }
    }
}
