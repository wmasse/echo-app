# Spotifriend 2 — architecture and who owns what

Spotifriend (remember who put you on, and keep their picks) and Echo (build mixes from a few songs) are now
one app for **iPhone, iPad and Mac**, working with **Spotify or Apple Music** (or neither: the public
Apple catalog gives search, artwork and 30-second previews with no account).

```
project.yml                     xcodegen spec → Spotifriend.xcodeproj (git-ignored, regenerate)
Config/Base.xcconfig            includes Config/Secrets.xcconfig (git-ignored: Spotify client ID, Last.fm key, team)
Packages/SpotifriendKit/
  SFCore        models, LibraryStore (JSON in the App Group), service FACADES + BACKEND PROTOCOLS, mocks, sample data
  SFDesign      the "Liner Notes" design system: tokens + embedded controls (see Docs/DESIGN.md)
  SFProviders   LiveMusicBackend: Spotify + Apple Music + public catalog + cross-service matching
  SFEcho        LiveEchoBackend: Echo mix engine (Swift port), blends, taste match, taste summaries
  SFSocial      LiveSocialBackend: share links, invites, online layer (CloudKit), share cards
App/Shared/Shell                RootView (tabs on iPhone, sidebar on Mac), AppContainer (builds live services)
App/Shared/Features/<Feature>   SwiftUI features, shared by iOS and macOS
App/iOS, App/macOS              @main entry points, platform-only views (menu bar, commands, scenes)
Extensions/ShareExtension       iOS share extension      Extensions/Widgets   WidgetKit
Extensions/Intents              App Intents / Shortcuts (compiled into both apps)
Spotifriend/                    the original Mac-only app (read-only reference: Spotify client, views)
```

## How the pieces talk

The UI only ever talks to five observable objects from `SFCore`, injected with `.withServices(...)`:

| Object | What it is | Backend protocol | Live implementation |
|---|---|---|---|
| `LibraryStore` | friends, picks, sent, activity, mixes, profile | — | itself |
| `MusicHub` | accounts, search, playback, now playing, playlists | `MusicBackend` | `SFProviders.LiveMusicBackend` |
| `EchoCenter` | mix building, taste match, summaries | `EchoBackend` | `SFEcho.LiveEchoBackend` |
| `SocialCenter` | incoming shares, links, inbox, activity | `SocialBackend` | `SFSocial.LiveSocialBackend` |
| `AppRouter` | navigation, sheets, toasts, deep links | — | itself |

Every protocol has a `Mock…Backend` in `SFCore/Mocks.swift`, and `AppServices.preview()` gives a fully
populated in-memory app for SwiftUI previews. Launch with `-SFDemo` to run the real app on sample data.

**Contracts are frozen.** Don't change `SFCore` public API, the feature entry-point type names/initializers,
or `project.yml` targets without asking the lead. If you need something added to `SFCore`, message the lead
with the exact signature; meanwhile put a small extension in your own module/folder.

## Ownership (parallel sessions — never edit outside your area)

| Session | Owns (may create/edit) |
|---|---|
| lead | `SFCore`, `SFDesign` (existing files), `Docs/`, `project.yml` until handed to shell, merges |
| providers | `Packages/SpotifriendKit/Sources/SFProviders/**`, `Tests/SFProvidersTests/**` |
| echo | `Sources/SFEcho/**`, `Tests/SFEchoTests/**` |
| social | `Sources/SFSocial/**`, `Tests/SFSocialTests/**`, `App/Shared/Features/Social/**`, `Extensions/ShareExtension/**`, a branch in `~/vibebox` for web landing pages |
| friends | `App/Shared/Features/Friends/**`, `Features/Picks/**`, `Features/AddMusic/**` |
| mixes | `App/Shared/Features/Mixes/**`, `Features/NowPlaying/**`, `Features/Insights/**` |
| shell | `App/Shared/Shell/**`, `App/iOS/**`, `App/macOS/**`, `Features/Onboarding/**`, `Features/Settings/**`, `Extensions/Widgets/**`, `Extensions/Intents/**`, `project.yml` |

New reusable UI components go in **your own feature folder** (e.g. `Features/Friends/Components/`), not in
`SFDesign`. If one is generally useful, tell the lead and it may be promoted.

## Building

```bash
xcodegen generate
xcodebuild -project Spotifriend.xcodeproj -scheme SpotifriendiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Spotifriend.xcodeproj -scheme SpotifriendMac build
cd Packages/SpotifriendKit && swift test
```

Use a private `-derivedDataPath` per session (e.g. `.build/dd-<session>`) so parallel builds don't collide.
Both apps must build before you hand back. Commit to your own branch only; never push.

## Platform realities (designed around, not ignored)

- **Spotify Web API** apps in Development Mode allow 5 users and need a Premium owner; Extended Quota needs a
  registered business with 250k MAU. So Spotify sign-in is a power feature, never a requirement. Without it we
  still: parse Spotify links (oEmbed, no auth), open items in the Spotify app, read now playing from the
  Spotify **Mac** app via AppleScript, and match songs to Apple's catalog for previews.
- **Apple Music** via MusicKit needs the MusicKit service enabled on the App ID and a signed build. Unsigned
  builds degrade to the public iTunes Search API (search, artwork, 30s previews, links) and, on Mac, the Music
  app via AppleScript; on iOS `MPMusicPlayerController.systemMusicPlayer` can play store IDs.
- **Last.fm** commercial use needs a commercial agreement; the key is injected at build time, never committed.
  Production should proxy Echo's similarity calls through the Echo server (myechosounds.com).
- **CloudKit** (online social layer, iCloud sync) needs a team-signed build. Links work with no server at all.
