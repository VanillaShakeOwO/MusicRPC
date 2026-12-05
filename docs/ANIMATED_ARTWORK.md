# Animated album artwork

## How to use it
1. Put your Discord Application ID in **Discord Application** (animated and static artwork both need it).
2. In **Animated Album Artwork**, turn on **Enable Animated Artwork**.
3. Enter an HTTPS URL to an animated GIF, WebP or AVIF. `{title}`, `{artist}` and `{album}` are replaced with
   the current song and URL-encoded, e.g. `https://example.com/artwork/{artist}/{album}.gif`.
4. Leave **Fall Back to Static Artwork** on if you want the normal album cover whenever the animated URL is
   missing, invalid, not really animated, or rejected by Discord.

The line of grey text under the settings shows what was actually sent for the current song.

## How the artwork is chosen
1. Animated enabled and URL builds correctly and the file's contents are verified animated -> animated URL.
2. Otherwise (and fallback on, or no animated URL was configured) -> the static iTunes-matched cover.
3. Animated disabled -> static cover only.
The small badge (Apple Music icon) is independent of all of this.

## Apple Music Motion Artwork: findings
- `MPMediaItem.artwork` is a local static `UIImage`. This app does not use it for Discord; it needs a URL.
- The app gets the cover from the iTunes Search API (`artworkUrl100`, upscaled to 600x600). That is a static JPEG.
- `MPMediaItemAnimatedArtwork` is for an app to *supply* animated artwork for its own Now Playing card. It does
  not read Apple Music's Motion Artwork.
- MusicKit's `Artwork` is a static image description. No public MediaPlayer/MusicKit API exposes the Motion
  Artwork video.
- So automatic extraction is NOT implemented, and the app does not claim it. Even if the video were obtainable,
  Discord can only display an image from a public HTTPS URL, so it would need converting to GIF/WebP and hosting
  somewhere, which would need a server.
