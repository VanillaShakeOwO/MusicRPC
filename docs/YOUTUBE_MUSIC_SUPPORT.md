# YouTube Music support

This build adds YouTube Music as a MusicRPC source.

## Live detection

The app makes a best-effort query to the existing optional MediaRemote probe and matches the iOS app bundle identifier `com.google.ios.youtubemusic`. MediaRemote is a private iOS framework. Its symbols, callback behavior, and entitlement access are not public contracts; live detection may return no data on normally signed or sideloaded devices. This is explicitly experimental and is not guaranteed.

## Public-link import

The Music Sources screen accepts HTTPS links from `music.youtube.com`, `youtube.com`, and `youtu.be`. It resolves the video ID, requests public YouTube oEmbed metadata, and attempts to match the track to Apple's public iTunes catalog to obtain an album name and cover art. Some videos, private/age-restricted content, and non-music videos may not resolve as expected. oEmbed does not provide live play/pause state, duration, or playback position.

No Google account credentials, YouTube Data API key, or YouTube Music subscription are requested or embedded.

## Discord presentation

The source is sent through the existing RPCEngine. The track artwork remains the large image, the YouTube Music app icon is used as the small badge when Discord accepts the uploaded asset, and existing presence templates/settings remain in control of the text.
