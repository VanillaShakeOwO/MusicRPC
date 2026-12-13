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

## Missing covers and the small badge
- Discord shows the small image in the big slot when no large image is sent. So the Apple Music badge is now only
  sent together with a cover; if no cover is found, nothing is shown instead of the icon.
- Static cover matching: first a song search (artist + title must match; "(feat. X)" or "- Remastered" style
  suffixes are tolerated only when the album also matches), then an album search (artist + album must match).
  Matching also tries the album artist, which fixes songs with featured artists.
- A real "no match" is remembered for 60 s; a network error is simply retried. As soon as a cover is found, the
  presence is refreshed.

## App design
- Three tabs: **Live** (start/stop and a preview of your Discord card), **Style** (text, display, presets, animated
  artwork, with the preview pinned at the top so changes show instantly) and **Connections** (Discord, sources).
- The screen's glow is taken from the current album cover (average colour of the static artwork).
- The coral dot is "on air": it pulses only while you are connected and sharing. The equalizer moves only while
  music is playing. Both stop when Reduce Motion is on.
- The small Apple Music / Spotify badge in the preview is a stand-in; Discord shows the real icon.

## Covers for every song
Static covers are looked up in this order (first hit wins):
1. **Catalog ID:** Apple Music gives each catalog song an ID (`playbackStoreID`). An exact lookup on the iTunes
   API by that ID needs no name matching, so obscure songs in Apple's catalog resolve too.
2. **Song search**, then 3. **album search** (artist and title/album must match; see above).
4. **Your own library:** for songs Apple's catalog doesn't know (local files, uploads, some imports) the cover
   stored in the phone's music library is read, resized to 600 px, and uploaded once per album to the GitHub
   repo from the Cover hosting section. Discord then fetches it from raw.githubusercontent.com.
   - The repo must be public, so those covers become public. File names are hashes, not song names.
   - Uploads are serialized with the animated-artwork uploads so GitHub commits never collide.
   - "Forget auto-created artwork" clears the app's memory of hosted covers and GIFs (repo files stay).
If no GitHub repo/token is set, the status line on the Live tab says so instead of silently showing nothing.

## Lyrics tab (Spicy Lyrics-style, for Apple Music and Spotify)
- Lyrics come from LRCLIB (free, no key): exact lookup by artist + title + album + length, then the title without
  "(feat. X)" style suffixes, then a fuzzy search that only accepts the same title and a similar length.
  Each song is fetched once and cached on the phone.
- The current line scales up and each word fills left to right; past and upcoming lines dim and blur with
  distance; the view auto-scrolls; the background drifts in the cover's colors (static with Reduce Motion).
- Word timing is ESTIMATED: LRCLIB gives line times only, so words are spread across each line by length.
  Real syllable timing would need a different data source.
- Apple Music position is read live from the Music app's player. Spotify position is extrapolated from the last
  poll (every 2 s), so it can drift slightly.
- Tap a line to seek (Apple Music only). The slider menu shifts lyrics earlier or later in 0.25 s steps.
- If a song has only plain lyrics it shows them unsynced; otherwise "No lyrics found" or "Instrumental".

## Spotify not showing
The app now says why. Under Connections > Music sources (and on the Live tab while sharing) it shows one of:
no Client ID, not logged in, login expired, Spotify says nothing is playing (Private Session hides playback),
HTTP 401 (log in again), HTTP 403 (your account must be listed under Users and Access in your Spotify developer
app), rate limited, or "ad or podcast". Fix whatever it names.

Discord also draws its own Spotify card when Spotify is linked to your account. MusicRPC cannot remove that card.
To make this app's card the only one: Discord > Settings > Connections > Spotify > turn off
"Display Spotify as your status".

## Lyrics providers
`LyricsProvider` is the plug-in point (Lyrics.swift). The first provider that returns word-synced lyrics wins;
otherwise the best answer does (word-synced > line-synced > plain). LRCLIB is the fallback. Enhanced LRC
("<mm:ss.xx>word") is parsed into real word times; held words (over 0.9 s) swell slightly when timings are real.
`SpicyLyricsProvider` is a placeholder until the API docs and a client key are available. The key field in
Connections stores a client key in the Keychain and rejects secret keys (sl_sk_).


## Alternate album editions

When automatic Motion Artwork is requested for an album whose title ends in a recognized re-release label
(for example Deluxe, Expanded, Anniversary, Super Deluxe, Bonus, Platinum, Complete, Legacy, Gold, Tour,
Limited, International, Remastered, Reissue, or selected retailer-exclusive editions), MusicRPC can look up
the base/original album by the same artist.

It only borrows the original album's animation if the current edition's static cover and the original
release's iTunes artwork pass a perceptual difference-hash similarity check. If the covers are too different,
the original edition is ignored and the app searches for the exact album instead. The track's displayed
title, artist, album, and static cover are not changed. The resulting GIF is cached under the currently
playing edition's cache key and hosted filename.

This is a conservative visual check, not a guarantee of catalog equivalence. If the current cover URL or
the original catalog artwork cannot be downloaded, the app does not assume the covers match.

## Spotify playback support

Automatic Apple Music motion-artwork lookup also works while Spotify is playing. MusicRPC uses Spotify's track title, album, and album-artist metadata as the search terms for the same Apple Music motion-artwork service used by Apple Music playback. The returned motion video is converted to a GIF on-device and hosted in the configured public GitHub repository. Spotify's own static album image remains the fallback when no Apple motion artwork exists or conversion is unavailable.

This is a catalog match, not a guarantee that every Spotify release has an Apple Music motion-artwork equivalent. Deluxe editions, regional releases, and alternate album metadata can affect matching.

## Design (Kawaii version)
Pastel candy colors with warm cocoa text, polka-dot backgrounds, chunky outlines like stickers, rounded type.
The background tints to a pastel of the current cover. The cover is a sticker with a bow and a pink shadow; a
heart rides along the progress bar; a little cloud buddy (original drawing) bounces and blinks while you are
sharing and naps when you are not; hearts, stars and sparkles drift upward while music plays. Motion stops with
Reduce Motion. This version installs next to the other one (different name and bundle ID, so tokens must be
entered again). It needs iOS 16.1 or later.

## Paused state, locked defaults
- Paused: a paused song stays on Discord with " · Paused" (editable) added to line 2 and no moving progress bar.
  When Spotify reports no playback (or can't be reached), the last Spotify song is shown as paused. After 30
  minutes with nothing playing it is removed from Discord.
- Mini presence: the activity name defaults to {artist}, which is what Discord shows next to "Listening to"
  in the member list and DM list. Old saved names of "Music", "{app}" or "Listening to Music" are moved to
  {artist} once; anything you wrote yourself is kept.
- Spotify badge: Spotify's app icon (Apple's App Store lookup), registered as an external asset like the Apple
  Music one. Only sent together with a cover.
- Fixed values: Spotify Client ID (873afc09...) is built in and hidden; the GitHub repository
  (https://github.com/VanillaShakeOwO/MusicRPC) is shown but cannot be changed. The token must have
  Contents: read and write on that repository.
- Lyrics appearance (Lyrics tab > textformat button, or Settings > Lyrics > Appearance): size, typeface,
  alignment, line spacing, blur, word-by-word fill, motion, timing offset.
- Presets were removed.
