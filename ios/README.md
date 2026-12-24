# DB Music (iPhone)

The SwiftUI music player for iPhone (iOS 17+, portrait). See the main [README](../README.md) for how to install and use it.

## Build
```bash
brew install xcodegen
cd ios && xcodegen generate && open DotBase.xcodeproj
```
In Xcode, pick your Apple ID under Signing & Capabilities → Team, connect your phone and press Run.
Or run the *iOS IPA* workflow in GitHub Actions and download the unsigned IPA from Artifacts.

## Structure
| File | Role |
|---|---|
| Core/Library.swift | Scanning files, tags and covers, import, playlists, play counts |
| Core/Player.swift | AVPlayer, queue, shuffle and repeat, lock screen controls, resume |
| Core/Lyrics.swift | .lrc, embedded and .txt lyrics |
| Views/MiniPlayer.swift | Bottom bar and swipe gestures |
| Views/FullPlayer.swift | Full player, lyrics, Up Next, About |
| Views/LibraryViews.swift | Songs, Albums, Artists, Playlists |
