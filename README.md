# DotBase for iPhone

DotBase on your iPhone, as two apps:

- **DB Music:** plays the songs stored on your phone, with lyrics, covers, a swipeable player and lock screen and AirPods controls.
- **DotBase:** brings DotBase's TV (with live IPTV channels), Media, Edu, Star and Link sections to your phone, plus **Remote**, a remote control for your Samsung TV.

## Get it
1. Download `dbmusic.ipa` or `dotbase.ipa` from [Releases](../../releases/latest).
2. Install it with **Sideloadly** or **AltStore** and your own Apple ID.
3. On the iPhone, trust the developer in Settings → General → VPN & Device Management, and turn on Settings → Privacy & Security → **Developer Mode**.

With a free Apple ID the app has to be refreshed every 7 days (AltStore does this for you).

## Add music to DB Music
- Songs → **+** → *Import Songs or Folder*.
- Or copy files into the **DotBase** folder in the Files app; the app scans it when you come back.
- Lyrics: a `.lrc` or `.txt` file with the same name as the song, or lyrics inside the song.
- Supported: mp3, m4a, aac, flac, wav, aiff, alac.

## Gestures
| Where | Gesture | What it does |
|---|---|---|
| Mini player | Swipe left / right | Next / previous song |
| Mini player | Tap or swipe up | Open the full player |
| Full player cover | Tap | Play / pause |
| Full player | Pull down | Close |
| Lyrics | Tap a line | Jump to that line |
| Song lists | Swipe right / left | Play next, queue / delete, add to playlist |

## For developers
- `ios/`: the DB Music SwiftUI app. Build on a Mac with `brew install xcodegen && cd ios && xcodegen generate && open DotBase.xcodeproj`.
- `src/`, `src-tauri/`: the DotBase app built for iPhone with Tauri.
- GitHub Actions builds both IPAs (`.github/workflows/ios.yml`, `ios-dotbase.yml`).
