// MARK: - Apple Music (system Music app only)
enum AppleMusicSource {
    static func requestAccess() async -> Bool {
        await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    static func current() async -> Track? {
        let p = MPMusicPlayerController.systemMusicPlayer
        guard let item = p.nowPlayingItem else { return nil }
        let isPlaying = (p.playbackState == .playing)
        let title = item.title ?? "Unknown"
        let artist = item.artist ?? "Unknown"
        let album = item.albumTitle ?? ""
        let storeID = item.playbackStoreID
        let artURL = await fetchArtwork(storeID: storeID, title: title, artist: artist, album: album)
        
        return Track(title: title, artist: artist, album: album,
                     durationMs: Int(item.playbackDuration * 1000),
                     positionMs: Int(p.currentPlaybackTime * 1000),
                     isPlaying: isPlaying,
                     artworkURL: artURL,
                     animatedArtworkURL: nil,
                     source: .appleMusic)
    }

    private static var cache: [String: URL] = [:]
    
    private static func clean(_ text: String) -> String {
        let patterns = [
            "\\s*\\((?:feat|ft|with|prod)\\.[^)]*\\)",
            "\\s*\\[(?:feat|ft|with|Explicit|Deluxe|Remix)[^\\]]*\\]",
            "\\s*-\\s*(?:Single|EP|Deluxe|Remix|Live).*$"
        ]
        var result = text
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func fetchArtwork(storeID: String, title: String, artist: String, album: String) async -> URL? {
        let cacheKey = !storeID.isEmpty && storeID != "0" ? "id:\(storeID)" : "\(title)|\(artist)|\(album)"
        if let cached = cache[cacheKey] { return cached }
        
        if !storeID.isEmpty, storeID != "0", let url = await lookupByStoreID(storeID) {
            cache[cacheKey] = url
            return url
        }
        
        let primaryArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? artist
        let cleanTitle = clean(title)
        let cleanAlbum = clean(album)
        
        if !cleanAlbum.isEmpty, let url = await searchITunes(term: "\(cleanAlbum) \(primaryArtist)", targetTitle: cleanAlbum, targetArtist: primaryArtist, entity: "album") {
            cache[cacheKey] = url
            return url
        }
        
        if let url = await searchITunes(term: "\(cleanTitle) \(primaryArtist)", targetTitle: cleanTitle, targetArtist: primaryArtist, entity: "song") {
            cache[cacheKey] = url
            return url
        }
        
        return nil
    }
    
    private static func lookupByStoreID(_ id: String) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "id", value: id)]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let art100 = first["artworkUrl100"] as? String else {
            return nil
        }
        return URL(string: art100.replacingOccurrences(of: "100x100", with: "300x300"))
    }
    
    private static func searchITunes(term: String, targetTitle: String, targetArtist: String, entity: String) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "term", value: term),
            .init(name: "entity", value: entity),
            .init(name: "limit", value: "10")
        ]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]], !results.isEmpty else {
            return nil
        }
        
        let bestMatch = results.first { item in
            let itemArtist = (item["artistName"] as? String) ?? ""
            let itemName = (item["trackName"] as? String) ?? (item["collectionName"] as? String) ?? ""
            let artistMatches = itemArtist.localizedCaseInsensitiveContains(targetArtist) || targetArtist.localizedCaseInsensitiveContains(itemArtist)
            let nameMatches = itemName.localizedCaseInsensitiveContains(targetTitle) || targetTitle.localizedCaseInsensitiveContains(itemName)
            return artistMatches && nameMatches
        } ?? results.first
        
        guard let best = bestMatch, let art100 = best["artworkUrl100"] as? String else { return nil }
        return URL(string: art100.replacingOccurrences(of: "100x100", with: "300x300"))
    }
}

// MARK: - Spotify Source Update
enum SpotifySource {
    static func current(token: String) async -> Track? {
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (d, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let item = j["item"] as? [String: Any] else { return nil }
        let isPlaying = j["is_playing"] as? Bool ?? false
        let artists = (item["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? ""
        let album = item["album"] as? [String: Any]
        let img = (album?["images"] as? [[String: Any]])?.first?["url"] as? String
        return Track(title: item["name"] as? String ?? "", artist: artists, album: album?["name"] as? String ?? "",
                     durationMs: item["duration_ms"] as? Int ?? 0, positionMs: j["progress_ms"] as? Int ?? 0,
                     isPlaying: isPlaying,
                     artworkURL: img.flatMap(URL.init), animatedArtworkURL: nil, source: .spotify)
    }
}
