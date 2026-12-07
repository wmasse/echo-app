# Echo

Remember who put you on to a song, keep your friends' picks in one place, and build mixes from a few songs.
Echo runs on **Mac** and iPhone and works with **Spotify**, **Apple Music**, or neither.

## Get the Mac app

You need **macOS 26 (Tahoe) or later**, on an Apple silicon or Intel Mac.

1. Download **Echo-mac.zip** from the [latest release](../../releases/latest).
2. Double-click the zip, then drag **Echo** into your **Applications** folder.
3. Open Echo. The first time, macOS stops it because the app isn't from the App Store:
   1. Click **Done** on the warning.
   2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to "Echo".
   3. Confirm with your password or Touch ID. From then on Echo opens normally.

   Prefer Terminal? This does the same thing:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Echo.app
   ```

## Connect your music

Open **Settings** in Echo (⌘,).

| Service | What you get |
|---|---|
| **Spotify** | Sign in, see what you're playing, save mixes as playlists. While Echo is in Spotify's development mode, **only invited Spotify accounts can sign in**: send the email of your Spotify account to the person who shared Echo with you, and they'll add you. |
| **Apple Music** | Search, artwork and 30-second previews from Apple's catalog. Library access needs a team-signed build, so the download uses the public catalog. |
| **Nothing** | Still works: add songs by pasting Spotify, Apple Music or song.link links, and hear previews. |

Echo can show who put you on to what's playing in Spotify or Music. The first time, macOS asks whether
Echo may control that app: click **OK**.

## Just want to look around?

Open Echo with sample friends, picks and mixes (nothing is saved):

```bash
open -a Echo --args -SFDemo
```

## Build it yourself

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/wmasse/echo-app.git
```

```bash
cd echo-app && cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
```

Fill in `Config/Secrets.xcconfig` (it's git-ignored). Every key is optional; without one, that feature is
simply off.

- `SPOTIFY_CLIENT_ID`: create an app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard)
  and add the redirect URI `spotifriend://spotify-callback` exactly.
- `LASTFM_API_KEY`: a free key from [last.fm/api](https://www.last.fm/api/account/create), used for mix suggestions.
- `DEVELOPMENT_TEAM`: your Apple team ID, only needed for Apple Music library access, iCloud and running on an iPhone.

Then generate the project and run it:

```bash
xcodegen generate && open Spotifriend.xcodeproj
```

Pick the **SpotifriendMac** scheme and press ⌘R (or **SpotifriendiOS** for iPhone).

To make a downloadable zip like the one in Releases:

```bash
Scripts/package-mac.sh
```

## How it's put together

- [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md): the modules and who owns what.
- [Docs/DESIGN.md](Docs/DESIGN.md): the design system.
- [Docs/FEATURES.md](Docs/FEATURES.md): the features and the research behind them.
- [Docs/SOCIAL.md](Docs/SOCIAL.md): sharing and the online layer.

The project, targets and bundle IDs are still called *Spotifriend* internally; the app is **Echo**.
