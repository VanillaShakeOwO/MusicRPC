import Foundation
import SwiftUI
import UIKit

// MARK: - Persistent feature data

struct ArtworkRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var artist: String
    var album: String
    var url: String
    var addedAt: Date = Date()
}

struct AlbumRule: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var artist: String
    var album: String
    var activityName: String = ""
    var details: String = ""
    var state: String = ""
    var animatedArtworkURL: String = ""
    var enabled: Bool = true
}

struct ManualArtworkMatch: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var artist: String
    var playingAlbum: String
    var artworkAlbum: String
    var artworkArtist: String? = nil
    var artworkURL: String = ""
}

struct ListeningRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var artist: String
    var album: String
    var source: String
    var playedAt: Date = Date()
    var artworkURL: String = ""
}

struct RPCProfile: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var config: RPCConfig
}

struct FeaturePreferences: Codable {
    var theme = "Kawaii Pink"
    var parallax = true
    var pulse = false
    var colorShift = false
    var particles = false
    var showSourceBadge = true
    var showAnimatedBadge = true
    var historyLimit = 200
}

@MainActor
final class MusicRPCFeatureStore: ObservableObject {
    static let shared = MusicRPCFeatureStore()
    @Published var artwork: [ArtworkRecord] = [] { didSet { persist(artwork, key: "feature.artwork") } }
    @Published var rules: [AlbumRule] = [] { didSet { persist(rules, key: "feature.rules") } }
    @Published var matches: [ManualArtworkMatch] = [] { didSet { persist(matches, key: "feature.matches") } }
    @Published var history: [ListeningRecord] = [] { didSet { persist(history, key: "feature.history") } }
    @Published var profiles: [RPCProfile] = [] { didSet { persist(profiles, key: "feature.profiles") } }
    @Published var preferences: FeaturePreferences { didSet { persist(preferences, key: "feature.preferences") } }

    private init() {
        artwork = Self.load([ArtworkRecord].self, key: "feature.artwork") ?? []
        rules = Self.load([AlbumRule].self, key: "feature.rules") ?? []
        matches = Self.load([ManualArtworkMatch].self, key: "feature.matches") ?? []
        history = Self.load([ListeningRecord].self, key: "feature.history") ?? []
        profiles = Self.load([RPCProfile].self, key: "feature.profiles") ?? []
        preferences = Self.load(FeaturePreferences.self, key: "feature.preferences") ?? FeaturePreferences()
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func record(_ track: Track) {
        guard track.isPlaying else { return }
        let key = "\(track.title.lowercased())|\(track.artist.lowercased())|\(track.album.lowercased())|\(track.source.rawValue)"
        guard history.first.map({ "\($0.title.lowercased())|\($0.artist.lowercased())|\($0.album.lowercased())|\($0.source)" }) != key else { return }
        history.insert(ListeningRecord(title: track.title, artist: track.artist, album: track.album,
                                       source: track.source.rawValue, artworkURL: track.artworkURL?.absoluteString ?? ""), at: 0)
        history = Array(history.prefix(max(25, preferences.historyLimit)))
    }

    func saveArtwork(artist: String, album: String, url: URL) {
        guard !artwork.contains(where: { $0.url == url.absoluteString }) else { return }
        artwork.insert(ArtworkRecord(artist: artist, album: album, url: url.absoluteString), at: 0)
    }

    func manualMatch(artist: String, album: String) -> ManualArtworkMatch? {
        let wantedArtist = MotionNaming.norm(artist)
        let wantedAlbum = MotionNaming.norm(album)
        return matches.first { match in
            MotionNaming.norm(match.artist) == wantedArtist &&
            MotionNaming.norm(match.playingAlbum) == wantedAlbum
        }
    }

    func savedArtwork(artist: String, album: String) -> URL? {
        let a = MotionNaming.norm(artist)
        let b = MotionNaming.norm(album)
        guard let item = artwork.first(where: {
            MotionNaming.norm($0.artist) == a && MotionNaming.norm($0.album) == b
        }) else { return nil }
        return URL(string: item.url)
    }

    func downloadArtwork(_ record: ArtworkRecord) async throws -> URL {
        guard let remote = URL(string: record.url), remote.scheme == "https" else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: remote)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw URLError(.badServerResponse) }
        let ext = remote.pathExtension.isEmpty ? "img" : remote.pathExtension
        let safe = record.album.replacingOccurrences(of: "[^A-Za-z0-9-]", with: "_", options: .regularExpression)
        let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(safe)-\(record.id.uuidString.prefix(8)).\(ext)")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    func exportHistory() -> URL? {
        guard let data = try? JSONEncoder().encode(history) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MusicRPC-Listening-History.json")
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
    }
}

// MARK: - Feature studio UI

struct FeatureStudioView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject private var store = MusicRPCFeatureStore.shared
    @State private var newProfileName = ""
    @State private var artist = ""
    @State private var playingAlbum = ""
    @State private var originalAlbum = ""
    @State private var artworkURL = ""
    @State private var ruleArtist = ""
    @State private var ruleAlbum = ""
    @State private var downloadMessage = ""

    var body: some View {
        Form {
            Section("Feature roadmap status") {
                Label("Multi-source deluxe matching (iTunes + MusicBrainz/Cover Art Archive)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("Manual match priority + saved-cover overrides", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("Artwork library previews and downloads", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("Live cover effects and source badges", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Label("Lyrics lookup and karaoke display", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Original-edition animation is only borrowed when the release covers pass a conservative visual similarity check. Manual matches are checked first.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Artwork effects") {
                Toggle("Subtle parallax", isOn: $store.preferences.parallax)
                Toggle("Pulse", isOn: $store.preferences.pulse)
                Toggle("Color shift", isOn: $store.preferences.colorShift)
                Toggle("Floating particles", isOn: $store.preferences.particles)
                Toggle("Show source badge", isOn: $store.preferences.showSourceBadge)
                Toggle("Show animated badge", isOn: $store.preferences.showAnimatedBadge)
                Text("Effects render on the Now Playing cover. Discord receives the original hosted artwork; local-only effects are not falsely represented as Discord animation.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Custom theme") {
                Picker("Theme", selection: $store.preferences.theme) {
                    ForEach(["Kawaii Pink", "Lavender Dream", "Mint Candy", "Blueberry Sky", "Peach Soda", "Midnight"] , id: \.self) { Text($0).tag($0) }
                }
                Text("Theme selection is saved. Full app-wide palette switching is scheduled for the theme-engine phase.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("RPC profiles") {
                TextField("Profile name", text: $newProfileName)
                Button("Save current settings as profile") {
                    let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    store.profiles.append(RPCProfile(name: name, config: settings.config))
                    newProfileName = ""
                }
                ForEach(store.profiles) { profile in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(profile.name).fontWeight(.semibold)
                            Text(profile.config.details + " · " + profile.config.state).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Load") { settings.config = profile.config }
                        Button(role: .destructive) { store.profiles.removeAll { $0.id == profile.id } } label: { Image(systemName: "trash") }
                    }
                }
            }

            Section("Manual album artwork matches") {
                TextField("Artist", text: $artist)
                TextField("Currently playing album", text: $playingAlbum)
                TextField("Original album to search", text: $originalAlbum)
                TextField("Optional animated artwork URL", text: $artworkURL)
                    .textInputAutocapitalization(.never).keyboardType(.URL)
                Button("Save manual match") {
                    guard !artist.isEmpty, !playingAlbum.isEmpty, !originalAlbum.isEmpty else { return }
                    store.matches.removeAll {
                        MotionNaming.norm($0.artist) == MotionNaming.norm(artist) &&
                        MotionNaming.norm($0.playingAlbum) == MotionNaming.norm(playingAlbum)
                    }
                    store.matches.insert(ManualArtworkMatch(artist: artist, playingAlbum: playingAlbum,
                                                            artworkAlbum: originalAlbum, artworkURL: artworkURL), at: 0)
                    artist = ""; playingAlbum = ""; originalAlbum = ""; artworkURL = ""
                }
                ForEach(store.matches) { match in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(match.playingAlbum).fontWeight(.semibold)
                        Text("Use artwork from \(match.artworkAlbum) · \(match.artworkArtist ?? match.artist)").font(.caption).foregroundStyle(.secondary)
                        Button("Delete match", role: .destructive) { store.matches.removeAll { $0.id == match.id } }
                    }
                }
            }

            Section("Per-album rules") {
                TextField("Artist", text: $ruleArtist)
                TextField("Album", text: $ruleAlbum)
                Button("Create rule for current song") {
                    let a = ruleArtist.isEmpty ? engine.currentTrack?.artist ?? "" : ruleArtist
                    let b = ruleAlbum.isEmpty ? engine.currentTrack?.album ?? "" : ruleAlbum
                    guard !a.isEmpty, !b.isEmpty else { return }
                    store.rules.append(AlbumRule(artist: a, album: b))
                    ruleArtist = ""; ruleAlbum = ""
                }
                ForEach(store.rules) { rule in
                    HStack {
                        VStack(alignment: .leading) { Text(rule.album).fontWeight(.semibold); Text(rule.artist).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Toggle("Enabled", isOn: Binding(get: { rule.enabled }, set: { value in
                            if let i = store.rules.firstIndex(where: { $0.id == rule.id }) { store.rules[i].enabled = value }
                        })).labelsHidden()
                        Button(role: .destructive) { store.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "trash") }
                    }
                }
                Text("Per-album presence overrides are outside this artwork-focused phase.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("Listening history") {
                Stepper("Keep up to \(store.preferences.historyLimit) tracks", value: $store.preferences.historyLimit, in: 25...1000, step: 25)
                if let url = store.exportHistory() {
                    ShareLink(item: url) { Label("Export history as JSON", systemImage: "square.and.arrow.up") }
                }
                if store.history.isEmpty { Text("Your listening history will appear as tracks play.").foregroundStyle(.secondary) }
                ForEach(store.history.prefix(50)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).fontWeight(.semibold)
                        Text("\(item.artist) · \(item.album)").font(.caption).foregroundStyle(.secondary)
                        Text(item.playedAt.formatted(date: .abbreviated, time: .shortened) + " · " + item.source).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                Button("Clear history", role: .destructive) { store.history.removeAll() }
            }

            Section("Artwork library & downloader") {
                if let track = engine.currentTrack, let url = engine.coverURL ?? track.animatedArtworkURL ?? track.artworkURL {
                    Button("Save current artwork to library") { store.saveArtwork(artist: track.artist, album: track.album, url: url) }
                }
                if store.artwork.isEmpty { Text("Saved artwork will appear here.").foregroundStyle(.secondary) }
                ForEach(store.artwork) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: item.url)) { phase in
                                if case .success(let image) = phase { image.resizable().scaledToFill() }
                                else { RoundedRectangle(cornerRadius: 10).fill(Kawaii.lilac.opacity(0.5)).overlay(Image(systemName: "music.note")) }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.album).fontWeight(.semibold)
                                Text(item.artist).font(.caption).foregroundStyle(.secondary)
                                Text(item.addedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        HStack {
                            Button("Match current album") {
                                guard let track = engine.currentTrack else { return }
                                store.matches.removeAll {
                                    MotionNaming.norm($0.artist) == MotionNaming.norm(track.albumArtist ?? track.artist) &&
                                    MotionNaming.norm($0.playingAlbum) == MotionNaming.norm(track.album)
                                }
                                store.matches.insert(ManualArtworkMatch(
                                    artist: track.albumArtist ?? track.artist,
                                    playingAlbum: track.album,
                                    artworkAlbum: item.album,
                                    artworkArtist: item.artist
                                ), at: 0)
                                downloadMessage = "Motion artwork will be searched using \(item.album)."
                            }
                            .disabled(engine.currentTrack == nil)
                            Button("Download") {
                                Task {
                                    do { let file = try await store.downloadArtwork(item); downloadMessage = "Saved to Files: \(file.lastPathComponent)" }
                                    catch { downloadMessage = "Download failed: \(error.localizedDescription)" }
                                }
                            }
                            Button("Remove", role: .destructive) { store.artwork.removeAll { $0.id == item.id } }
                        }
                    }
                }
                if !downloadMessage.isEmpty { Text(downloadMessage).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .kawaiiForm()
        .navigationTitle("Feature Studio")
        .navigationBarTitleDisplayMode(.inline)
    }
}
