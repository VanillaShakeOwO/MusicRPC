# Phase 3 — Discord Presence and Profiles

## Included

- Advanced activity type selection: Listening, Playing, Watching, and Competing.
- Existing activity name, details, state, hover text, timestamps, and paused-label templates remain supported.
- Added template tokens: `{albumArtist}`, `{source}`, and `{duration}` (in `m:ss` format). Existing `{title}`, `{artist}`, `{album}`, and `{app}` remain supported.
- Custom small badge image URL and hover text. The image must be publicly reachable over HTTPS and is registered through Discord's external-assets endpoint.
- Per-album overrides for activity name, details, state, cover hover text, custom badge URL/text, and animated artwork URL.
- Profile save, load, update, delete, and active-profile indicator. Saving a profile with an existing name updates it rather than creating a duplicate.
- Instant or Gentle transitions. Gentle adds a short delay before sending a changed presence and discards the pending update if the track changed during that delay.
- Existing settings decode with defaults for all new fields; album rules decode missing newly-added fields safely.

## Notes and platform limits

- Discord presence is sent as one Gateway activity update. Discord does not expose a client-side crossfade API for presence cards; Gentle is a short update delay, not a visual fade animation.
- Custom badge images must be externally accessible. A local file URL cannot be used by Discord clients.
- Profile selection is explicit: loading a profile applies it immediately. The active-profile marker is stored for the UI; subsequent manual setting edits do not silently rewrite the saved profile until Update is pressed.
- Album rules are matched using normalized album artist and album names. Empty override fields inherit the active global profile.

## Validation

`swiftc -frontend -parse MusicRPC/*.swift` passed. This is syntax parsing only; it is not an Xcode typecheck, archive, or device test. Build with the existing XcodeGen/GitHub Actions workflow and test each activity type, profile operation, custom badge URL, and album rule on-device.

## SoundCloud source (shared-link import)

This update adds a SoundCloud track-link import path to Music Sources. It resolves public SoundCloud URLs through SoundCloud's public oEmbed endpoint, obtains the track title/uploader/thumbnail, and routes the imported item through the existing RPC engine. For SoundCloud tracks, the large Discord image remains the track artwork and the small Discord image is forced to the official SoundCloud app icon (registered as an external Discord asset). Existing activity text templates are not rewritten.

Important platform boundary: iOS does not provide a public API that lets an unrelated app read SoundCloud's private live playback session. The import therefore remains active until the user clears it; it does not claim to know real pause/resume state, elapsed position, duration, or album metadata. oEmbed does not provide those fields. The SoundCloud API itself requires a registered application and OAuth 2.1/PKCE for user-scoped access; this implementation deliberately avoids requiring credentials for basic public-link metadata.

The app also accepts `musicrpc://soundcloud?url=<percent-encoded-track-url>` as an import deep link. A future share extension can send links through this route without changing the presence payload format.
