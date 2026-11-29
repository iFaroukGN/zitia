# GTA VI starter catalogue

The station directory lists the seven stations featured on [Rockstar's GTA VI music page](https://www.rockstargames.com/VI/music) as of 2026-11-27. Each entry's `featuredStationURL` links to its official preview. The bundled app catalogue uses the same station IDs and preview links.

`gta-vi.json` contains a curated subset of five songs each from Flash FM and The Chamber 106.6. Track titles, artist credits and station associations were checked against [Rockstar's GTA VI credits](https://www.rockstargames.com/VI/credits) on 2026-11-23. The station totals in this file describe the subset, not the complete station playlists.

The catalogue records source verification only. None of these tracks has been tested with ShazamKit or in-game audio. ISRC lists are empty until the recording identifiers are checked, and aliases are empty until actual recognition results have been reviewed. Do not treat an empty identifier list as evidence that an ISRC does not exist.

For each track, test recognition on an iPhone, compare the result to the credited recording, and add verified identifiers or carefully reviewed title-and-artist aliases before using them for automatic unlocking. Test gameplay audio separately. Avoid matching on title alone.

This file contains metadata and source links, not music or artwork. Inclusion in the credits does not grant rights to distribute recordings or other assets.

## Direct Spotify links

The iOS app reads the optional `spotifyURL` field on catalogue tracks. A valid
`https://open.spotify.com/track/<22-character ID>` shows **Open Spotify**. Missing
or invalid links, including discoveries outside the catalogue, show **Search Spotify**.
Opening a track does not request automatic playback. No Spotify credentials or
runtime API calls are needed in the app.

Use Python 3.9+ and a Spotify developer app to populate the links. Configure
`SPOTIFY_CLIENT_ID` and `SPOTIFY_CLIENT_SECRET` in your shell environment (keep
the secret out of source files and the iOS bundle). The script uses Spotify's
[Client Credentials flow](https://developer.spotify.com/documentation/web-api/tutorials/client-credentials-flow)
and [Search API](https://developer.spotify.com/documentation/web-api/reference/search).

From the repository root, preview a small batch, then populate the catalogues:

```sh
python3 catalog/resolve_spotify.py --market FR --dry-run --limit 10
python3 catalog/resolve_spotify.py --market FR
```

Choose the market you want to check; a link's availability can differ in other
countries. Both `ZiTiA-build/ZiTiA/gta-vi.json` (the full app catalogue) and
`catalog/gta-vi.json` (the starter subset) are updated by default, without copying
or replacing their other metadata. Repeated songs share search results within
the run. Existing valid URLs are preserved, so reruns search only unresolved
tracks. Use repeated `--catalogue PATH` arguments to override the defaults.
Remove a track's `spotifyURL` from both files to resolve it again.

The resolver prefers verified catalogue ISRCs. Otherwise it requires an exact
normalized title and full performer credit. Version words such as “live” and
“remix” remain significant. Composer-only and uncredited tracks require a
verified ISRC. Multiple distinct recordings, incomplete search results (more
than ten hits), or missing confident matches are left unresolved. Reissues with
the same ISRC can share a match. These conservative rules can leave valid songs
on search; review those recordings before manually adding a direct URL.

`catalog/spotify-link-report.json` records the outcome for each processed track;
`--report PATH` changes its destination. Dry runs write only the report. A limit
counts unique track searches, not HTTP requests. API failures stop the run
before catalogue writes; each successful file replacement is atomic. Rate
limits retry up to three times with a maximum 60-second wait per retry.
No recognition identifiers or recognition verification flags are changed.

Run the resolver's offline tests with:

```sh
python3 -m unittest discover -s catalog -p 'test_*.py' -v
```
