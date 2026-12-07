# SFSocial — sharing, invites, online layer

## What works with no server and no signing

- **Links** (`LinkCodec`, `SocialLinks`): picks, invites and mixes travel entirely inside the URL fragment.
  `https://myechosounds.com/s/{p,i,m}#<payload>` (universal) or `spotifriend://{p,i,m}#<payload>` (app).
  Payload = `A` + base64url(JSON) or `B` + base64url(raw DEFLATE of JSON), whichever is shorter. A pick link
  is ~250–300 characters; a 50-song mix stays under ~6 KB. Artwork/preview URLs are dropped when a service
  ID can re-derive them; mixes cap at 50 songs, invites at 5 favourites; notes at 500 characters.
  Decoding refuses unknown formats, payloads > 24 KB and inflated JSON > 256 KB.
  `?d=<payload>` is accepted as a fallback for apps that strip fragments.
- **Parsing** accepts both link forms, `www.`, `http`, and raw Spotify (`open.spotify.com`, `intl-xx`,
  `spotify:` URIs, `spotify.link`), Apple Music (`music.apple.com`, `geo.`, `itunes.apple.com`, `?i=` song
  IDs) and song.link URLs → `.musicLinks`.
- **PublicMusicResolver**: keyless lookups (iTunes lookup/search, Spotify oEmbed + `og:` tags) used by
  the share extension and to fill in artwork.
- **QRCode**: CoreImage QR for invite links.
- The web side lives in `~/vibebox` on branch `social-landing` (`lib/spotifriend/share-codec.ts` mirrors
  `LinkCodec`; keep them in step).

## Online layer (CloudKit) — needs a team-signed build

Everything goes through `CloudGate`: `CKContainer(identifier:)` is only called when Info.plist has
`SFCloudKitEnabled = YES`. Otherwise `isOnlineAvailable == false`, every online call throws
`SocialError.notConfigured`, and nothing crashes. With the key on, `isOnlineAvailable` follows
`CKContainer.accountStatus()` and updates on `.CKAccountChanged` (the backend is `@Observable`).

### Public database (container `iCloud.app.spotifriend`)

| Record type | Record name | Fields | Indexes |
|---|---|---|---|
| `Handle` | `h.<handle>` | handle, displayName, emoji, colorIndex, service | — (uniqueness = record name; only the creator may overwrite) |
| `InboxItem` | random | toHandle, fromHandle, payload (link codec string), sentAt | toHandle QUERYABLE, sentAt QUERYABLE + SORTABLE |
| `Activity` | `a.<handle>` | handle, payload (JSON, ≤50 items, ≤14 days), updatedAt | — |
| `Reaction` | `r.<from>.<to>.<hash>` | toHandle, fromHandle, itemKey, item, reaction, date | toHandle QUERYABLE, date QUERYABLE + SORTABLE |

Subscriptions: `inbox.<handle>` (InboxItem creation → alert + content-available) and `reactions.<handle>`
(silent), saved after claiming a handle. Inbox items older than 30 days are ignored; senders delete their own
after 30 days (only creators can delete in the public DB). Seen inbox items are remembered per device.

Privacy note: public-DB records are readable by any signed-in user who queries them, so an inbox item can be
read by someone who knows your handle. Links (the default) don't have this property. If that matters later,
move the inbox to `CKShare`-based zones or encrypt payloads to a per-user key.

### Private database: library sync

`LibraryCloudSync` (start with `LiveSocialBackend.startLibrarySync(store:)`) syncs friends, picks, sent,
mixes and the profile across your devices with `CKSyncEngine`: one record per entity in zone `Library`
(record types `Friend`, `Pick`, `SentPick`, `Mix`, `Profile`, field `json`), so concurrent edits to
different items never conflict; same-item conflicts keep the local edit on the server's change tag. Local
changes are found by observing `LibraryStore` and diffing per-entity SHA-256 digests. See the type's doc
comment for the full design.

### Turning it on (once there's an Apple Developer team)

1. In the developer portal, create the iCloud container `iCloud.app.spotifriend` and enable iCloud
   (CloudKit) + Push Notifications on `app.spotifriend.ios` and `app.spotifriend.mac`; enable Associated
   Domains on both.
2. `Config/Secrets.xcconfig`: set `DEVELOPMENT_TEAM`, and `SF_CLOUDKIT_ENABLED = YES`.
3. `project.yml` (shell/lead):
   - Info.plist of both apps: `SFCloudKitEnabled: $(SF_CLOUDKIT_ENABLED)` (default `NO` in Base.xcconfig).
   - Entitlements of both apps: `com.apple.developer.icloud-container-identifiers: [iCloud.app.spotifriend]`,
     `com.apple.developer.icloud-services: [CloudKit]`, `aps-environment: development` (iOS) /
     `com.apple.developer.aps-environment: development` (Mac),
     `com.apple.developer.associated-domains: [applinks:myechosounds.com]`.
   - iOS `UIBackgroundModes` += `remote-notification`; call `registerForRemoteNotifications()`.
4. CloudKit Console → schema: create the record types and indexes above in Development (or run once with
   a signed build and let them auto-create, then add the indexes), set security roles so `World` can read and
   `Authenticated` can create, then deploy to Production.
5. Universal links: deploy vibebox `social-landing` with `APPLE_TEAM_ID` set, and check
   `https://myechosounds.com/.well-known/apple-app-site-association`.
