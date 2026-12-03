struct RPCConfig: Codable {
    var enabled = true
    var showSpotify = true
    var showAppleMusic = true
    var activityName = "{app}"
    var details = "{title}"
    var state = "by {artist}"
    var largeText = "{album}"
    var showArtwork = true
    var showTimestamps = true
    var showSmallBadge = true
    var smallBadgeText = "{title}"
    var idleText = "Idle"
    var status = "online"
    var applicationID = ""
    var spotifyClientID = ""
    
    // New additions for Themes & Presets
    var activePreset = "Default"
    var appleMusicAssetKey = "playing" // Allows custom asset key per source
    var spotifyAssetKey = "playing"
}
