# Phase 2 — Artwork intelligence

## Implemented

- Deluxe/alternate-edition matching now checks the iTunes album catalog first, then MusicBrainz release groups with Cover Art Archive images when the first catalog has no visually safe candidate.
- Candidate covers are compared against the playing release using both a difference hash and an average hash. The original-release animation is borrowed only when both checks pass the conservative thresholds; otherwise the exact edition remains the fallback.
- Manual album matches are resolved before automatic lookup. A manual match can choose a different artwork artist and album, and can optionally supply a direct animated HTTPS URL.
- Manual animated URLs are validated as public HTTPS image URLs and then passed through the existing animated-format validator before Discord receives them.
- Saved artwork can be previewed in the library, downloaded to the app's Documents folder, and associated with the currently playing album as a manual artwork match.
- Saved library artwork is used as the static-cover override for its matching album.
- The Now Playing sticker now renders the enabled parallax, pulse, color-shift, and floating-particle effects. Source and animated badges are controlled by the saved preferences.

## Important behavior and limitations

- Local visual effects affect the app's Now Playing artwork only. Discord receives the original hosted image/GIF; the app does not claim that local SwiftUI effects are transmitted to Discord.
- MusicBrainz/Cover Art Archive is a fallback source and may have no matching cover. If neither catalog can verify a close visual match, the app does not borrow the original album's animation.
- A manual animated URL must serve a genuinely animated GIF, WebP, or AVIF to pass the existing validator.
- Phase 2 does not implement the separate Phase 3 presence editor, per-album presence templates, or Phase 4 visualizer/lyrics/theme work.

## Validation

- All Swift files passed `swiftc -frontend -parse` syntax parsing in the available environment.
- An Xcode/iOS build and on-device test were not run in this environment; syntax parsing does not replace Xcode type-checking, signing, or runtime validation.
