# DotBase for iPhone

DotBase on your iPhone: TV (with live IPTV channels), Media, Edu, Star, Link and Reminders, plus
**Remote**, a remote control for your Samsung TV. Signed in to DotBase on your computer with the same
profile, it shares your Edu YouTube lists, Link pages (Secret too, still encrypted) and IPTV lists
with it, and asks before copying films and series.

**DB Music**, the music player, now has its own repository: [DBmusic-ios](https://github.com/vagres91/DBmusic-ios).
Its earlier releases are still here under Releases (`dbmusic.ipa`).

## Get it
1. Download `dotbase.ipa` from [Releases](../../releases/latest).
2. Install it with **AltStore**, **SideStore** or **Sideloadly** and your own Apple ID.
3. On the iPhone, trust the developer in Settings → General → VPN & Device Management, and turn on Settings → Privacy & Security → **Developer Mode**.

With a free Apple ID the app has to be refreshed every 7 days (AltStore and SideStore do this for you).

## For developers
- `src/`, `src-tauri/`: the DotBase app, built for iPhone with Tauri.
- GitHub Actions builds the IPA (`.github/workflows/ios-dotbase.yml`); a tag like `ios-4.3.1` publishes it as a release.
