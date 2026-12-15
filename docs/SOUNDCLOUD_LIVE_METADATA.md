# SoundCloud live metadata status

Automatic SoundCloud system-metadata detection is disabled in this build.

The previous implementation invoked private MediaRemote symbols through dynamically loaded function pointers. Their ABI is undocumented; an incorrect callback signature can crash the app as soon as the RPC polling loop starts. The implementation has therefore been replaced with a safe nil-returning placeholder. It does not load or call MediaRemote.

## Current supported behavior

- Apple Music tracking continues through the existing public MediaPlayer APIs.
- Spotify tracking continues through the existing integration.
- SoundCloud tracks can still be imported by pasting a public track URL.
- SoundCloud artwork remains the large Discord image and the SoundCloud logo remains the small badge. Existing presence formatting is unchanged.

A future automatic SoundCloud detector must be verified on-device and use a supported or demonstrably safe integration before being enabled.
