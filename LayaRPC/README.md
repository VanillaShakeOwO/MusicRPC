# LayaRPC

A Laya-only iOS tweak that exports the Now Playing dictionary Laya publishes through `MPNowPlayingInfoCenter` to:

`group.com.music.laya.38594F6UG8/laya-nowplaying.plist`

MusicRPC reads that file through its matching App Group entitlement. The tweak does **not** query MediaRemote or attempt to read another app's private playback state; it runs inside Laya and observes Laya's own setter.

## Build

Build on macOS with Theos installed:

```sh
cd LayaRPC
make package FINALPACKAGE=1
```

The root GitHub Actions workflow builds the tweak package, extracts `LayaRPC.dylib`, and publishes both the raw dylib and `.deb` package as an artifact. The tweak is compiled for arm64 and arm64e.

## Install / injection requirements

- Inject `LayaRPC.dylib` into the Laya app process using a compatible tweak loader / repackaging workflow.
- The final signed Laya app must carry the `com.apple.security.application-groups` entitlement for `group.com.music.laya.38594F6UG8`.
- MusicRPC must be signed by the same Apple development team and carry the same App Group entitlement.
- A dylib copied into an IPA without a loader and correct load commands will not execute.

This is source code plus a build workflow, not a precompiled dylib. The tweak has not been tested on-device; hooking behavior and injection compatibility depend on the Laya build and loader.
