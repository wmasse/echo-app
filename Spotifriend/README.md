# Spotifriend

A Mac app for remembering **who put you on**. Save the friends you talk music with, file every song, album or artist they recommend under their name, and see whose taste actually hits.

## What it does

- **Friends.** Each friend gets an emoji or initials, a color, and notes ("roommate, all shoegaze").
- **Credit picks.** Add music by searching Spotify, grabbing what's playing now, picking from recently played, or pasting a whole group chat. Spotifriend finds every Spotify link in the pasted text. A song can be credited to more than one friend.
- **Drag and drop.** Drag songs out of the Spotify app onto a friend in the sidebar.
- **Up Next.** Everything you haven't listened to yet. Picks get marked as heard automatically once you've played 30 seconds of them in Spotify.
- **Reactions.** Mark picks as Heard, Loved, or Not for me.
- **Spotify controls.** Play, queue, save to your Liked Songs, open in Spotify.
- **Playlists per friend.** One click makes (and keeps in sync) a private "Put on by Maya" playlist in your Spotify.
- **Menu bar.** Shows who put you on to the song that's playing. If nobody has been credited yet, one click credits a friend.
- **Insights.** Who sends you the most, whose taste hits (the share of their picks you loved), picks per month, artists more than one friend recommended, and the picks that have waited longest.
- **Your data stays local.** It's a plain JSON file in `~/Library/Application Support/Spotifriend/`, with Export and Import backup in the File menu. Spotify tokens are stored in the Keychain.

## Setup

### 1. Build

You only need the Xcode Command Line Tools (`xcode-select --install`):

```bash
./scripts/build-app.sh
open build/Spotifriend.app
```

To install it, drag `build/Spotifriend.app` into `/Applications`. If you have full Xcode, you can also open `Package.swift` in Xcode and run it from there.

### 2. Connect Spotify (about 2 minutes)

1. Go to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and click **Create app**.
2. Under **Redirect URIs**, add exactly `http://127.0.0.1:43821/callback`. Spotify rejects `localhost`.
3. Tick **Web API** and save.
4. Copy the app's **Client ID** into Spotifriend's setup screen and click **Connect Spotify**.

You don't need a client secret, because the app signs in with OAuth PKCE.

**Spotify Development Mode limits (since Feb 2026):** the app owner needs Spotify **Premium**, and an app can have up to 5 users. If Spotify says your account isn't registered, add your Spotify email under **User Management** in the dashboard.

## Notes

- The app targets the post–February 2026 Spotify Web API: `/me/library` for saving, `/me/playlists` and `/playlists/{id}/items` for playlists, and a search limit of 10.
- **Build glitch workaround:** some Command Line Tools installs have a stale `/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap`, which breaks Swift builds with `redefinition of module 'SwiftBridging'`. The build script works around it automatically. The permanent fix is:
  ```bash
  sudo rm /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
  ```
- The app is ad-hoc signed. After you rebuild it, macOS may ask once to let Spotifriend use its Keychain item. Click **Always Allow**.

## Project layout

```
Sources/Spotifriend/
  App/        App entry, menu commands, navigation state, now-playing monitor
  Model/      Friends, picks, reactions, and the JSON-backed store
  Spotify/    PKCE sign-in, loopback redirect server, Web API client, link parsing
  Views/      Sidebar, lists, friend pages, add sheet, insights, menu bar, settings
scripts/      build-app.sh, icon generator
```
