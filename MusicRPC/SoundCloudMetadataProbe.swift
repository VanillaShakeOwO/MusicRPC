import Foundation
import UIKit
import MediaPlayer
import Darwin

/// Experimental reader for the system Now Playing session.
/// This uses private MediaRemote symbols and is deliberately isolated behind dlsym so
/// the app still launches if Apple removes or changes the framework/symbols.
/// It is not a supported iOS API and may return nil on stock or future iOS builds.
enum SoundCloudMetadataProbe {
    private static let framework: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY)

    private typealias InfoCallback = @convention(block) (NSDictionary?) -> Void
    private typealias InfoGetter = @convention(c) (DispatchQueue, InfoCallback) -> Void
    private typealias AppCallback = @convention(block) (NSString?) -> Void
    private typealias AppGetter = @convention(c) (DispatchQueue, AppCallback) -> Void

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let framework, let address = dlsym(framework, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    static func current() async -> Track? {
        guard let getApp: AppGetter = symbol("MRMediaRemoteGetNowPlayingApplicationDisplayID", as: AppGetter.self),
              let getInfo: InfoGetter = symbol("MRMediaRemoteGetNowPlayingInfo", as: InfoGetter.self) else {
            return nil
        }

        let appID: String? = await withCheckedContinuation { continuation in
            getApp(DispatchQueue.main) { value in
                continuation.resume(returning: value as String?)
            }
        }
        // SoundCloud's iOS bundle identifier. Do not mistake Apple Music/Spotify for SoundCloud.
        guard appID?.localizedCaseInsensitiveContains("soundcloud") == true else { return nil }

        let info: NSDictionary? = await withCheckedContinuation { continuation in
            getInfo(DispatchQueue.main) { value in
                continuation.resume(returning: value)
            }
        }
        guard let info else { return nil }

        func value(_ keys: [String]) -> Any? {
            for key in keys {
                if let found = info[key] { return found }
            }
            return nil
        }
        func string(_ keys: [String]) -> String? {
            guard let raw = value(keys) as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        guard let title = string(["kMRMediaRemoteNowPlayingInfoTitle", "title"]) else { return nil }
        let artist = string(["kMRMediaRemoteNowPlayingInfoArtist", "artist"]) ?? "SoundCloud"
        let album = string(["kMRMediaRemoteNowPlayingInfoAlbum", "album"]) ?? ""
        let duration = (value(["kMRMediaRemoteNowPlayingInfoDuration", "duration"]) as? NSNumber)?.doubleValue ?? 0
        let elapsed = (value(["kMRMediaRemoteNowPlayingInfoElapsedTime", "elapsedTime"]) as? NSNumber)?.doubleValue ?? 0
        let rate = (value(["kMRMediaRemoteNowPlayingInfoPlaybackRate", "playbackRate"]) as? NSNumber)?.doubleValue ?? 1
        let artworkString = string(["kMRMediaRemoteNowPlayingInfoArtworkURL", "artworkURL"])
        let artworkURL = artworkString.flatMap(URL.init(string:)).flatMap {
            AnimatedArtworkURL.isAllowedPublicHTTPS($0) ? $0 : nil
        }

        return Track(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            animatedArtworkURL: nil,
            isPlaying: rate > 0,
            positionMs: max(0, Int(elapsed * 1000)),
            durationMs: max(0, Int(duration * 1000)),
            source: .soundcloud,
            albumArtist: artist
        )
    }
}
