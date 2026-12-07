import Foundation

/// Trimmed copies of real API responses (no network in tests).
enum Fixtures {
    static func data(_ s: String) -> Data { Data(s.utf8) }

    static let spotifySearch = """
    {
      "tracks": { "href": "x", "limit": 10, "next": null, "offset": 0, "total": 2, "items": [
        { "id": "0VjIjW4GlUZAMYd2vXMi3b", "name": "Blinding Lights", "type": "track", "duration_ms": 200040,
          "is_local": false, "preview_url": null, "uri": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b",
          "external_ids": { "isrc": "usug11904206" },
          "artists": [ { "id": "1Xyo4u8uXC1ZmMpatF05PJ", "name": "The Weeknd" } ],
          "album": { "id": "4yP0hdKOZPNshxUOjY0cZj", "name": "After Hours", "release_date": "2020-03-20", "album_type": "album",
                     "images": [ { "url": "https://i.scdn.co/image/640", "width": 640, "height": 640 },
                                 { "url": "https://i.scdn.co/image/300", "width": 300, "height": 300 },
                                 { "url": "https://i.scdn.co/image/64", "width": 64, "height": 64 } ] } },
        null,
        { "id": "local", "name": "My Local File", "type": "track", "is_local": true, "artists": [] }
      ] },
      "albums": { "items": [ { "id": "4yP0hdKOZPNshxUOjY0cZj", "name": "After Hours", "release_date": "2020",
                               "artists": [ { "id": "1", "name": "The Weeknd" } ], "images": [] } ] },
      "artists": { "items": [ { "id": "1Xyo4u8uXC1ZmMpatF05PJ", "name": "The Weeknd", "images": [] } ] },
      "playlists": { "items": [ null, { "id": "37i9dQZF1DXcBWIGoYBM5M", "name": "Today's Top Hits",
                     "owner": { "id": "spotify", "display_name": "Spotify" }, "images": [] } ] }
    }
    """

    static let spotifyCurrentlyPlaying = """
    { "timestamp": 1, "progress_ms": 45000, "is_playing": true, "currently_playing_type": "track",
      "item": { "id": "0VjIjW4GlUZAMYd2vXMi3b", "name": "Blinding Lights", "type": "track", "duration_ms": 200040,
                "artists": [ { "id": "1", "name": "The Weeknd" } ],
                "album": { "id": "2", "name": "After Hours", "images": [] } } }
    """

    static let spotifyCurrentlyPlayingEpisode = """
    { "progress_ms": 1000, "is_playing": true, "currently_playing_type": "episode",
      "item": { "id": "ep1", "name": "A Podcast", "type": "episode", "show": { "name": "Show" } } }
    """

    static let spotifyRecentlyPlayed = """
    { "items": [
      { "played_at": "2026-12-06T21:15:03.123Z", "track": { "id": "0VjIjW4GlUZAMYd2vXMi3b", "name": "Blinding Lights", "type": "track",
        "artists": [ { "name": "The Weeknd" } ], "external_ids": { "isrc": "USUG11904206" } } },
      { "played_at": "2026-12-06T21:11:00Z", "track": { "id": "0VjIjW4GlUZAMYd2vXMi3b", "name": "Blinding Lights", "type": "track",
        "artists": [ { "name": "The Weeknd" } ], "external_ids": { "isrc": "USUG11904206" } } },
      { "played_at": "2026-12-06T21:05:00Z", "track": { "id": "3n3Ppam7vgaVa1iaRUc9Lp", "name": "Mr. Brightside", "type": "track",
        "artists": [ { "name": "The Killers" } ] } },
      { "played_at": "bad", "track": null }
    ] }
    """

    static let spotifySavedTracks = """
    { "href": "https://api.spotify.com/v1/me/tracks?offset=0&limit=50", "limit": 50, "offset": 0, "total": 120,
      "next": "https://api.spotify.com/v1/me/tracks?offset=50&limit=50",
      "items": [
        { "added_at": "2026-12-01T10:00:00Z", "track": { "id": "3n3Ppam7vgaVa1iaRUc9Lp", "name": "Mr. Brightside", "type": "track",
          "duration_ms": 222973, "artists": [ { "name": "The Killers" } ], "external_ids": { "isrc": "USIR20400274" },
          "album": { "id": "x", "name": "Hot Fuss", "release_date": "2004-06-07", "images": [ { "url": "https://i.scdn.co/a", "width": 300, "height": 300 } ] } } },
        { "added_at": "2026-11-01T10:00:00Z", "track": null }
      ] }
    """

    static let spotifyDevices = """
    { "devices": [ { "id": null, "name": "Broken", "type": "Speaker", "is_active": false, "is_restricted": false },
                   { "id": "abc", "name": "Kitchen", "type": "Speaker", "is_active": false, "is_restricted": false } ] }
    """

    static let spotifyError = """
    { "error": { "status": 404, "message": "Player command failed: No active device found", "reason": "NO_ACTIVE_DEVICE" } }
    """

    static let itunesSearch = """
    { "resultCount": 4, "results": [
      { "wrapperType": "track", "kind": "song", "artistId": 479756766, "collectionId": 1499378108, "trackId": 1499378615,
        "artistName": "The Weeknd", "collectionName": "After Hours", "trackName": "Blinding Lights",
        "trackViewUrl": "https://music.apple.com/us/album/blinding-lights/1499378108?i=1499378615&uo=4",
        "previewUrl": "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview/preview.m4a",
        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/100x100bb.jpg",
        "releaseDate": "2019-11-29T12:00:00Z", "trackTimeMillis": 200040 },
      { "wrapperType": "collection", "collectionType": "Album", "artistId": 479756766, "collectionId": 1499378108,
        "artistName": "The Weeknd", "collectionName": "After Hours",
        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/ab/cd/source/100x100bb.jpg", "releaseDate": "2020-03-20T07:00:00Z" },
      { "wrapperType": "artist", "artistType": "Artist", "artistName": "The Weeknd", "artistId": 479756766 },
      { "wrapperType": "track", "kind": "podcast", "trackId": 5, "trackName": "Not music" }
    ] }
    """

    static let itunesDuet = """
    { "resultCount": 1, "results": [
      { "wrapperType": "track", "kind": "song", "trackId": 1440841363, "artistName": "Lady Gaga & Bradley Cooper",
        "collectionName": "A Star Is Born Soundtrack", "trackName": "Shallow", "trackTimeMillis": 215733,
        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg" } ] }
    """

    static let songLink = """
    { "entityUniqueId": "SPOTIFY_SONG::0VjIjW4GlUZAMYd2vXMi3b", "userCountry": "US",
      "pageUrl": "https://song.link/s/0VjIjW4GlUZAMYd2vXMi3b",
      "linksByPlatform": {
        "spotify": { "url": "https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b", "entityUniqueId": "SPOTIFY_SONG::0VjIjW4GlUZAMYd2vXMi3b" },
        "appleMusic": { "url": "https://geo.music.apple.com/us/album/_/1499378108?i=1499378615", "entityUniqueId": "ITUNES_SONG::1499378615" },
        "youtube": { "url": "https://www.youtube.com/watch?v=x", "entityUniqueId": "YOUTUBE_VIDEO::x" }
      },
      "entitiesByUniqueId": {
        "SPOTIFY_SONG::0VjIjW4GlUZAMYd2vXMi3b": { "id": "0VjIjW4GlUZAMYd2vXMi3b", "type": "song", "title": "Blinding Lights",
          "artistName": "The Weeknd", "thumbnailUrl": "https://i.scdn.co/image/x", "apiProvider": "spotify" },
        "ITUNES_SONG::1499378615": { "id": "1499378615", "type": "song", "title": "Blinding Lights", "artistName": "The Weeknd",
          "thumbnailUrl": "https://is1-ssl.mzstatic.com/image/thumb/x/512x512bb.jpg", "apiProvider": "itunes" },
        "YOUTUBE_VIDEO::x": "unexpected shape"
      } }
    """

    static let spotifyOEmbed = """
    { "html": "<iframe></iframe>", "width": 456, "height": 152, "version": "1.0", "provider_name": "Spotify",
      "provider_url": "https://spotify.com", "type": "rich", "title": "Blinding Lights",
      "thumbnail_url": "https://image-cdn-ak.spotifycdn.com/image/ab67616d00001e02", "thumbnail_width": 300, "thumbnail_height": 300 }
    """

    /// open.spotify.com/embed/track/… (trimmed; shape as served Dec 2026).
    static let spotifyEmbedTrack = """
    <!DOCTYPE html><html><head><title>Spotify Embed</title></head><body><div id="__next"></div>
    <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"type":"track",
    "name":"Blinding Lights","uri":"spotify:track:0VjIjW4GlUZAMYd2vXMi3b","id":"0VjIjW4GlUZAMYd2vXMi3b","title":"Blinding Lights",
    "artists":[{"name":"The Weeknd","uri":"spotify:artist:1Xyo4u8uXC1ZmMpatF05PJ"}],"releaseDate":{"isoString":"2020-03-20T00:00:00Z"},
    "duration":200040,"isPlayable":true,"audioPreview":{"url":"https://p.scdn.co/mp3-preview/51c08d92"},
    "visualIdentity":{"backgroundBase":{"alpha":255,"blue":16,"green":16,"red":112},
    "image":[{"url":"https://image-cdn-fa.spotifycdn.com/image/300","maxHeight":300,"maxWidth":300},
             {"url":"https://image-cdn-fa.spotifycdn.com/image/64","maxHeight":64,"maxWidth":64}]}},
    "embeded_entity_uri":"spotify:track:0VjIjW4GlUZAMYd2vXMi3b"},"settings":{}}},"__N_SSP":true},"page":"/track/[id]"}</script></body></html>
    """

    static let spotifyEmbedAlbum = """
    <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"type":"album",
    "name":"After Hours","id":"4yP0hdKOZPNshxUOjY0cZj","title":"After Hours","subtitle":"The Weeknd","releaseDate":null,"duration":0,
    "trackList":[{"uri":"spotify:track:6b5P51m8xx2XA6U7sdNZ5E","title":"Alone Again"}],
    "coverArt":{"sources":[{"url":"https://i.scdn.co/image/640","width":640,"height":640}]}}}}}}}</script>
    """

    static let spotifyEmbedMissing = """
    <html><body>Page not found</body></html>
    """
}
