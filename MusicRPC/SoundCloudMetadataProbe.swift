import Foundation
import CoreFoundation
import Darwin

/// Best-effort reader for the system Now Playing session.
/// MediaRemote is private and may be denied by iOS entitlements. All symbol lookups are optional,
/// the callback is time-bounded, and no artwork blobs are force-cast or decoded here.
enum SoundCloudMetadataProbe {
    private static let soundCloudBundleID = "com.soundcloud.TouchApp"
    private static let frameworkPath = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
    private static let callbackQueue = DispatchQueue(label: "musicrpc.mediaremote.callback")
    private static let stateLock = NSLock()
    private static var cachedHandle: UnsafeMutableRawPointer?
    private static var attemptedLoad = false
    private(set) static var status = "Waiting for MediaRemote check"

    private typealias InfoCallback = @convention(c) (DispatchQueue, @escaping ([String: Any]?) -> Void) -> Void
    private typealias DisplayIDCallback = @convention(c) (DispatchQueue, @escaping (CFString?) -> Void) -> Void
    private typealias IsPlayingCallback = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void

    private final class BoolCompletionGate {
        private let lock = NSLock()
        private var completed = false
        private let continuation: CheckedContinuation<Bool?, Never>
        init(_ continuation: CheckedContinuation<Bool?, Never>) { self.continuation = continuation }
        func finish(_ value: Bool?) {
            lock.lock()
            guard !completed else { lock.unlock(); return }
            completed = true
            lock.unlock()
            continuation.resume(returning: value)
        }
    }

    private final class StringCompletionGate {
        private let lock = NSLock()
        private var completed = false
        private let continuation: CheckedContinuation<String?, Never>
        init(_ continuation: CheckedContinuation<String?, Never>) { self.continuation = continuation }
        func finish(_ value: String?) {
            lock.lock()
            guard !completed else { lock.unlock(); return }
            completed = true
            lock.unlock()
            continuation.resume(returning: value)
        }
    }

    private final class CompletionGate {
        private let lock = NSLock()
        private var completed = false
        private let continuation: CheckedContinuation<[String: Any]?, Never>

        init(_ continuation: CheckedContinuation<[String: Any]?, Never>) {
            self.continuation = continuation
        }

        func finish(_ value: [String: Any]?) {
            lock.lock()
            guard !completed else { lock.unlock(); return }
            completed = true
            lock.unlock()
            continuation.resume(returning: value)
        }
    }

    private static func setStatus(_ value: String) {
        stateLock.lock(); status = value; stateLock.unlock()
    }

    private static func function() -> InfoCallback? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if !attemptedLoad {
            attemptedLoad = true
            cachedHandle = dlopen(frameworkPath, RTLD_NOW | RTLD_LOCAL)
        }
        guard let handle = cachedHandle,
              let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") else { return nil }
        return unsafeBitCast(symbol, to: InfoCallback.self)
    }

    private static func fetchInfo(timeout: TimeInterval = 1.25) async -> [String: Any]? {
        guard let getInfo = function() else {
            setStatus("MediaRemote unavailable on this iOS build")
            return nil
        }
        return await withCheckedContinuation { continuation in
            let gate = CompletionGate(continuation)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                gate.finish(nil)
            }
            callbackQueue.async {
                getInfo(callbackQueue) { info in
                    gate.finish(info)
                }
            }
        }
    }

    private static func fetchDisplayID(timeout: TimeInterval = 1.25) async -> String? {
        stateLock.lock()
        let handle = cachedHandle
        stateLock.unlock()
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationDisplayID") else { return nil }
        let getDisplayID = unsafeBitCast(symbol, to: DisplayIDCallback.self)
        return await withCheckedContinuation { continuation in
            let gate = StringCompletionGate(continuation)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { gate.finish(nil) }
            callbackQueue.async { getDisplayID(callbackQueue) { value in
                gate.finish(value.map { $0 as String })
            } }
        }
    }

    private static func fetchIsPlaying(timeout: TimeInterval = 0.8) async -> Bool? {
        stateLock.lock()
        let handle = cachedHandle
        stateLock.unlock()
        guard let handle, let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") else { return nil }
        let getIsPlaying = unsafeBitCast(symbol, to: IsPlayingCallback.self)
        return await withCheckedContinuation { continuation in
            let gate = BoolCompletionGate(continuation)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { gate.finish(nil) }
            callbackQueue.async { getIsPlaying(callbackQueue) { value in gate.finish(value) } }
        }
    }

    private static func string(_ info: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = info[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func number(_ info: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let value = info[key] as? NSNumber { return value.doubleValue }
            if let value = info[key] as? Double { return value }
        }
        return nil
    }

    static func current() async -> Track? {
        await current(for: .soundcloud, bundleID: soundCloudBundleID, displayName: "SoundCloud")
    }

    static func current(for source: MusicSource, bundleID expectedBundleID: String, displayName: String) async -> Track? {
        guard let info = await fetchInfo() else {
            if status == "MediaRemote unavailable on this iOS build" { return nil }
            setStatus("No response from MediaRemote (access may be restricted)")
            return nil
        }

        // Different iOS releases have used different keys; accept only string identifiers.
        let bundleID = await fetchDisplayID() ?? string(info, keys: [
            "kMRMediaRemoteNowPlayingApplicationDisplayID",
            "kMRMediaRemoteNowPlayingApplicationBundleIdentifier",
            "kMRMediaRemoteNowPlayingInfoClientBundleIdentifier",
            "clientBundleIdentifier"
        ])
        guard bundleID?.caseInsensitiveCompare(expectedBundleID) == .orderedSame else {
            setStatus(bundleID == nil ? "MediaRemote returned metadata, but no app identifier" : "Other media app is active")
            return nil
        }

        guard let title = string(info, keys: ["kMRMediaRemoteNowPlayingInfoTitle", "title"]),
              let artist = string(info, keys: ["kMRMediaRemoteNowPlayingInfoArtist", "artist"]) else {
            setStatus("\(displayName) is active, but track metadata is unavailable")
            return nil
        }
        let album = string(info, keys: ["kMRMediaRemoteNowPlayingInfoAlbum", "album"]) ?? ""
        let duration = max(0, Int((number(info, keys: ["kMRMediaRemoteNowPlayingInfoDuration", "duration"]) ?? 0) * 1000))
        let elapsed = max(0, Int((number(info, keys: ["kMRMediaRemoteNowPlayingInfoElapsedTime", "elapsedTime"]) ?? 0) * 1000))
        let rate = number(info, keys: ["kMRMediaRemoteNowPlayingInfoPlaybackRate", "playbackRate"]) ?? 1
        let isPlaying = await fetchIsPlaying() ?? (rate > 0)

        let artwork: URL?
        switch source {
        case .youtubeMusic:
            artwork = await YouTubeMusicSource.lookupArtwork(title: title, artist: artist)
        default:
            artwork = await SoundCloudSource.lookupArtwork(title: title, artist: artist)
        }
        setStatus("\(displayName) detected via system metadata")
        return Track(
            title: title,
            artist: artist,
            album: album,
            artworkURL: artwork,
            animatedArtworkURL: nil,
            isPlaying: isPlaying,
            positionMs: elapsed,
            durationMs: duration,
            source: source,
            albumArtist: artist
        )
    }
}
