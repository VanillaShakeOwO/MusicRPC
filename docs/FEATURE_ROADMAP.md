# MusicRPC Kawaii — Feature Roadmap

## Implementation principles

- Preserve the existing SwiftUI app, Discord gateway, Apple Music/Spotify readers, motion-artwork pipeline, lyrics session, and pastel visual language.
- Keep all feature data local by default. Never upload listening history or user-created artwork without an explicit action.
- Treat album/artist matching as a confidence-ranked lookup. Never substitute artwork when the visual match is uncertain.
- Keep Discord presence updates centralized in `RPCEngine`; UI pages edit configuration and feature data, not the Gateway directly.
- Maintain backward-compatible `RPCConfig` decoding as settings evolve.

## Priority order

### Phase 1 — Local feature foundation (started in this release)
1. Persistent feature store and version-tolerant local data models.
2. Listening history capture and JSON export.
3. RPC profile save/load.
4. Manual album-to-artwork matching records.
5. Per-album rule records.
6. Artwork library records and explicit HTTPS download to the app's Documents folder.
7. Feature Studio entry point and local preference controls.

### Phase 2 — Artwork intelligence
1. Smart Artwork Search: query Apple Music/iTunes and configured artwork sources; normalize title/artist/edition tokens; rank candidate results.
2. Deluxe/original matching: compare current and candidate cover images perceptually; require a high-confidence visual match before borrowing motion artwork.
3. Manual matching precedence: user mappings override automated candidates; include a clear reset action.
4. Artwork Library Manager: preview, tag, associate, replace, remove, and export locally saved artwork.
5. Artwork Downloader: download validated HTTPS assets with content-type/size checks, safe filenames, and duplicate detection.
6. Animated Artwork Effects: implement on-device parallax, pulse, color shift, and particles as preview/cover effects; effects must not falsely claim to be native motion artwork.

### Phase 3 — Presence engine
1. Advanced Presence Editor: live preview, placeholder reference, field validation, per-source templates, conditional text, and character limits.
2. Multiple RPC Profiles: create, rename, duplicate, activate, and delete profiles; define whether profiles switch manually or by source.
3. Per-Album Rules: exact/normalized album + artist matching; optional overrides for activity name, details, state, artwork URL, and badge.
4. Custom Discord Badges: map approved Discord application assets to source/animated/custom badge choices; validate asset keys before sending.
5. Transition Effects: debounce rapid metadata changes, retain old artwork briefly, and avoid unnecessary Gateway updates. Discord presence itself cannot display arbitrary client-side crossfades, so transitions apply to in-app preview and update timing.

### Phase 4 — Listening and lyrics experience
1. Listening History: searchable history, date/source filters, deduplication policy, retention controls, JSON/CSV export, and clear-all.
2. Smart Lyrics: provider abstraction, source attribution, synced/unsynced fallback, confidence scoring, caching, and manual correction. Existing LRCLIB/karaoke support remains the baseline.
3. Live Music Visualizer: use only audio data the app is legitimately able to access. If no source provides live waveform data, offer metadata-driven visual modes and clearly label them; do not fabricate audio-reactive output.
4. Custom Themes: centralized semantic palette and typography tokens, theme preview, import/export, and consistent application across all screens.

## Acceptance tests

- Existing settings decode without losing user values.
- History adds a record only when the playing track identity changes and respects retention limits.
- Profile load restores its captured RPCConfig; deleting a profile never changes the active configuration.
- Manual artwork mapping wins over automated candidates; low-confidence visual comparisons never substitute art.
- Downloads accept HTTPS only, reject failed HTTP responses, and write atomically inside Documents.
- Album rules match both artist and album and cannot leak an override to another artist's identically named album.
- Presence templates render correctly for Apple Music and Spotify and stay within Discord's supported field limits.
- No feature silently uploads listening history or private local files.

## Phase 2 status — artwork intelligence

Implemented in the Phase 2 source update: iTunes plus MusicBrainz/Cover Art Archive edition matching with conservative cover fingerprints; manual album/artist overrides and direct animated URL priority; saved artwork preview/download and static-cover override; and live Now Playing cover effects and badges. See `PHASE2_ARTWORK_INTELLIGENCE.md` for behavior and limitations.

## Phase 3 — Discord presence and profiles

Implemented in `PHASE3_DISCORD_PRESENCE.md`: activity type selection, additional template tokens, custom Discord small badge, per-album presence overrides, profile save/load/update/delete, and gentle delayed presence updates. The Gentle transition is a delay because Discord's Gateway does not provide a presence-card crossfade API.
