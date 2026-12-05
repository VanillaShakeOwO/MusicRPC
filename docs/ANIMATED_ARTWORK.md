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

## Auto-create from Apple Music (on-device)
For Apple Music songs the app can build the animated artwork itself:
1. It asks the motion artwork API (default `https://artwork.m8tec.top`, changeable in settings) for the album's
   motion artwork. The API returns an HLS video playlist (`.m3u8`), not an image.
2. It plays that video silently on the phone and samples about 10 frames per second (real time, so it takes about
   as long as the clip, roughly 15-30 s with the app open).
3. It encodes a GIF with ImageIO. If the GIF is over 8 MB it drops every other frame until it fits.
4. It uploads the GIF to your GitHub repo through the contents API and waits until
   `raw.githubusercontent.com` serves it.
5. It remembers the public URL, so each album is converted once. The static cover shows until then.

### Setup
1. Create a **public** GitHub repo (it must be public so Discord can fetch the GIFs).
2. Create a fine-grained personal access token: only that repository, permission **Contents: Read and write**.
3. In the app: Animated Album Artwork -> Enable Animated Artwork -> Auto-Create from Apple Music, then enter
   `owner/repo`, the token, and (optionally) branch/folder.
4. Play an Apple Music album. The grey status line shows the progress.

### Notes and risks
- The motion artwork API is a third-party site that scrapes Apple Music, not an official Apple API. It can break.
- Hosting Apple's and the labels' animations in a public repo may draw a takedown notice.
- If the repo is private, or the token is wrong, the status line says so and the static cover is used.
- The manual URL template still works and is used when no auto-created GIF exists for the song.
- "Forget Auto-Created Artwork" clears the app's memory of what it converted. It does not delete repo files.
