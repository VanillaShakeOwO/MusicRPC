# Laya live detection

MusicRPC identifies the iOS Laya app using its bundle identifier `com.music.laya`.
The identifier is taken from Laya's iOS XcodeGen project configuration. Laya publishes
an iOS background audio media session, so MusicRPC attempts to read its system Now Playing
metadata through the existing optional MediaRemote experiment.

This is still experimental: MediaRemote is a private framework and iOS may deny access to
third-party callers. A successful bundle-ID match is not guaranteed on a normally signed
or sideloaded build. Failure is isolated and falls back to public YouTube URL import.

The persisted internal source enum remains `YouTube Music` for backward compatibility with
existing MusicRPC settings/history; the user-facing label and small Discord badge say `Laya`.
