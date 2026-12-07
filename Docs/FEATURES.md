# Features — what similar apps do, and what we ship

Research summary (Dec 2026). Sources: TechCrunch on Airbuds (Sep 2025) and Drops (Nov 2026), Spotify newsroom
coverage of Blend, stats.fm App Store listing and Featurebase, Musicboard / Rate.fm listings and TechRadar review,
Odesli docs, Spotify developer blog on Extended Access (Apr 2025).

| App | What people love | What we take |
|---|---|---|
| Airbuds (5M MAU) | Home-screen widget of friends' live listening; emoji reactions; weekly recap; invite-gated features | Friends-listening widget, reactions on sends, weekly recap card, invite flow |
| Spotify Blend | Taste-match %, "the song that brings you together", blend playlist for up to 10 | Blends with any friends, taste match, bridge song, who-added-what |
| stats.fm | Compare stats with friends, common artists/tracks, "soulmates" | "In common" on every friend profile, compatibility ranking |
| Musicboard / Rate.fm | Ratings (half stars), short reviews, diary of listens, lists | Half-star ratings, notes, listening diary, mixes as lists |
| Drops | 10–30s snippets, swipe through, droplists, send directly | Preview-first Up Next "listening deck", send to a friend in two taps |
| SoundCrew / song.link | Share from any service, opens on theirs | Every share opens on Spotify **or** Apple Music |
| Echo (ours) | Seeds → mix with library/discovery balance, Echo score, share link, save playlist | Whole engine, now friend-aware |
| Spotifriend 1 (ours) | Who put you on; menu bar; paste a group chat; auto mark heard; per-friend playlists; hit rate | All of it, on iPhone too |

## Feature map (owner in brackets)

**Friends & picks** [friends]
- Friend profiles: hero with avatar + taste headline + adaptive colour; *Put you on* (their picks, by reaction),
  *You loved* (their picks you loved), *Listening* (linked friends' live/recent), *You sent them*, *In common*,
  *Mixes with them*, stats (hit rate, avg rating, picks/month), taste tags, notes.
- Home: Up Next as a preview-first deck (swipe/arrow keys: love / heard / not for me), "new from friends", now
  playing "who put you on", weekly recap card.
- Library: every pick, filter by friend / reaction / kind / rating / source, sort, search, bulk actions.
- Add music: search (works with no account), now playing, recently played, paste links or a whole group chat,
  drag & drop (Mac), credit several friends, their note.
- Friend editor: name, emoji or photo (Contacts on iOS), colour, notes, taste tags, preferred service.
- Ratings (½–5), notes, reactions, undo everywhere.

**Mixes (Echo)** [mixes + echo]
- Echo studio: 1–5 seeds, size, library vs discovery dial, songs-per-artist cap, include friends' picks.
- Mix *for* a friend (built from what they like), *from* a friend ("Maya radio"), **Blend** you + friends with
  taste match + bridge song + who-contributed-what.
- Mix detail: reorder, swap a track (next-best candidate), Echo score badges, play, save to Spotify / Apple
  Music, share link, send to the friend it's for.
- Insights: whose taste hits, picks over time, shared artists, longest-waiting picks, compatibility ranking.
- Now playing bar (iOS tab accessory) and Mac menu bar panel: who put you on, credit in one click.

**Music services** [providers]
- Sign in with Spotify (PKCE via ASWebAuthenticationSession, both platforms) and/or Apple Music (MusicKit).
- Keyless public catalog: search, artwork, previews (iTunes Search), Spotify link metadata (oEmbed).
- Cross-service matching by ISRC then normalized name/artist; song.link fallback.
- Playback: service playback, preview playback (AVPlayer), Mac app control via AppleScript.
- Save to library, playlists per friend, Up Next playlist, mix playlists.

**Social** [social]
- Send a pick: link that opens in the app (adds it, credited to you) or on the web for people without it.
- Invite card link: one tap adds you as their friend, with a few favourites.
- Shared mixes. Share cards (taste card, "who put me on", mix cover) as images for stories.
- Online layer (when iCloud + team signing): handles, inbox, live listening, reactions, iCloud sync.
- iOS share extension: share from Spotify/Apple Music/Safari → pick friend(s) → saved.

**Platform** [shell]
- iPhone tabs with Liquid Glass + now-playing accessory; Mac sidebar, menu bar, commands, keyboard shortcuts.
- Onboarding: connect either service (or skip), import a v1 backup, add first friends.
- Settings: accounts, preferred service, auto-mark heard, backups, privacy, about.
- Widgets: Up Next, a friend's latest picks, friends listening. App Intents / Shortcuts / Siri.
- Spotlight indexing of friends and picks, Handoff between devices.
