# SoundCloud MediaRemote experiment

MusicRPC now makes a best-effort, time-bounded query to Apple's private MediaRemote framework while the RPC loop is running.

- Reads the system Now Playing dictionary through `MRMediaRemoteGetNowPlayingInfo`.
- Reads the active app identifier through `MRMediaRemoteGetNowPlayingApplicationDisplayID` and only accepts `com.soundcloud.TouchApp`.
- Reads play/pause state through `MRMediaRemoteGetNowPlayingApplicationIsPlaying` when available.
- Uses a bounded callback wait and optional symbol lookup. Missing symbols, missing callbacks, or denied access return `nil` and leave the existing Apple Music / Spotify / manual-import paths running.
- Looks up a candidate static cover through Apple's public iTunes Search endpoint when metadata is available.

## Important limitations

MediaRemote is private API. It is not a supported iOS app interface, and iOS may deny the request to a normally signed or sideloaded app through sandbox/entitlement checks. A timeout is treated as unavailable, not as proof that SoundCloud is not playing. The probe does not control SoundCloud playback and does not guarantee metadata or artwork access.

This is an experiment for device verification, not a guaranteed cross-version feature. If the device denies access, reliable automatic detection without SoundCloud's API would require a different architecture or privileged execution environment.
