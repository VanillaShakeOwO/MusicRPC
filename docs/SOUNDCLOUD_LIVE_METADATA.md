# SoundCloud live metadata experiment

MusicRPC now attempts to identify SoundCloud as the system Now Playing app through dynamically loaded MediaRemote symbols:

- `MRMediaRemoteGetNowPlayingApplicationDisplayID`
- `MRMediaRemoteGetNowPlayingInfo`

The probe is isolated in `SoundCloudMetadataProbe.swift` and uses `dlopen`/`dlsym`, so missing symbols do not prevent app launch. It checks that the active app identifier contains `soundcloud` before translating metadata into a SoundCloud `Track`.

## Important limitations

MediaRemote is a private Apple framework. This is unsupported, can be blocked by iOS sandboxing, can change without notice, and may return no metadata on stock iOS. It is not guaranteed to work on iOS 27.3 RC or later. A successful Swift parse is not proof that the runtime API is callable.

The manual public SoundCloud URL import remains as a fallback. Discord presence layout and the SoundCloud badge/artwork selection path are unchanged. Album metadata is only populated if the system metadata dictionary supplies it; otherwise the album line remains empty rather than inventing an album name.

## Device test

1. Install the IPA built from this source.
2. Start MusicRPC and play a track in SoundCloud.
3. Check whether the status changes to `SoundCloud: ...` and whether the presence updates.
4. If it does not, the private interface is unavailable on that device/build; use the manual import fallback.
