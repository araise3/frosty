# About this fork

This is a fork of [Frosty](https://github.com/tommyxchow/frosty) for iPhone.
It isn't on the App Store; it's sideloaded with SideStore/AltStore and kept
up to date by GitHub Actions. [SIDESTORE.md](SIDESTORE.md) covers the build
and update pipeline; this page covers what the fork changes and how to use it.

All features below except [Videos](#videos-vods) are **iOS only** and apply
to the **native player** (Settings → Video → Native player). Otherwise,
Android and the WebView player behave like upstream.

## What's different from upstream

| Change | Where | Code |
|---|---|---|
| Ad blocking via proxies (TTV LOL PRO-style) | Settings → Ad blocking | `lib/screens/channel/video/playlist_proxy.dart`, `lib/screens/settings/ad_block_settings.dart` |
| Instant, locked fixed-quality switches | Quality menu in the player | [araise3/flutter-native-video-player](https://github.com/araise3/flutter-native-video-player) (see its `FORK.md`) |
| Low latency mode | Settings → Video → Low latency | `promoteTwitchPrefetch` in `playlist_proxy.dart` |
| Playback diagnostics, GitHub upload | Settings → Diagnostics | `lib/utils/diagnostics.dart`, `lib/utils/diagnostics_upload.dart`, `lib/screens/settings/diagnostics_settings.dart` |
| Update notice for sideloaded builds | Snackbar on launch | `lib/utils/fork_update.dart` |
| SideStore/AltStore relaunch links ignored | — | `isSideloadStoreCallback` in `fork_update.dart` |
| Firebase analytics/crash reporting off | — | `lib/main.dart`, `ios/Runner/Info.plist` |
| Own bundle ID `com.frostyfork.frosty` | — | `ios/Runner.xcodeproj/project.pbxproj` |
| Videos (VODs): list incl. hidden ones, playback, resume, quality menu | Chat menu → Videos; Past broadcasts on an offline channel | `lib/screens/channel/vods/`, `lib/apis/vodvod_api.dart`, `lib/utils/vod_discovery.dart` |
| Stream Rewind: go back in a live stream, chat stays live (iOS) | Timeline bar and ⟲30 button in the live player | `lib/screens/channel/rewind/`, DVR mode in [araise3/flutter-native-video-player](https://github.com/araise3/flutter-native-video-player) |

## Ad blocking

Twitch decides whether to insert ads based on where two requests come from:
the stream's master playlist (Usher) and its per-quality playlists (Video
Weaver). Like the [TTV LOL PRO](https://github.com/younesaassila/ttv-lol-pro)
browser extension, the fork sends only those requests through an HTTP proxy
in an ad-free country; the video segments themselves load directly from
Twitch.

Apple's player can't be pointed at a proxy for some hosts only, so the app
runs a small local playlist server (`127.0.0.1`). The player loads playlists
from it; it fetches them from Twitch through the proxy and passes the
segment URLs through unchanged.

### Settings → Ad blocking

- **Block ads via proxy**: on/off.
- **Proxies**: tried in order; if all fail, playlists load directly. Formats:
  `host:port` or `user:password@host:port` (TTV LOL PRO's format; the port
  defaults to 3128). Only plain HTTP proxies work, not SOCKS/HTTPS.
  - **Add proxy**, **Remove** (bin icon), drag to reorder.
  - **Import from PAC file**: reads the `PROXY` entries from a PAC URL (e.g.
    TTV LOL PRO's sponsor PACs), with optional username/password. Importing
    also turns on Full mode and token proxying, matching what those PACs do.
  - **Test proxies**: checks each proxy can reach Twitch and shows the round
    trip. "Proxy needs credentials" means the login is missing or wrong.
  - **Reset to default**: TTV LOL PRO's free public proxy.
- **Last stream country**: the country Twitch saw for the last proxied
  stream. If it's your own country, the proxy isn't working.
- **Mode**
  - *Optimized* (default, like TTV LOL PRO's "optimized proxies"): only the
    first request per quality playlist is proxied. If an ad still shows up,
    the app fetches a new token and replacement playlists once.
  - *Full*: every playlist refresh goes through the proxy. More proxy
    traffic, no ad replacement.
- **Proxy token requests**: also sends the playback access token request
  (GQL) through the proxy, so the token and the playlists come from the same
  country. Recommended with a private proxy. This is the part of TTV LOL
  PRO's "Passport" levels that matters for the native player; the rest of
  Passport proxies twitch.tv web pages and other GQL calls the app doesn't
  make for video.
- **Whitelisted channels**: these load without the proxy.

### Recommended setup with a TTV LOL PRO sponsor proxy

One entry, Optimized mode, token proxying on:

```
USERNAME:PASSWORD@stable.restricted.api.cdn-perfprod.com:6691
```

Optionally add the regional address of the same pool underneath as a
fallback (e.g. `USERNAME:PASSWORD@eu.restricted.api.cdn-perfprod.com:6691`).
Proxy passwords are stored in the app's settings like other preferences and
are masked in the UI and in diagnostics.

## Instant quality switches

Upstream asks Apple's player for "at most this resolution". The player only
applies that from its next download, so the few seconds it has buffered keep
playing at the old quality, and it may still drop below the chosen quality on
a weak connection.

The fork's player plugin instead loads the chosen quality's playlist
directly: after a short reload (about 0.5–2 s) the new quality plays and
stays locked. **Auto** still adapts to the connection. Opening a channel at
a remembered fixed quality starts on Auto and then switches, so expect one
short reload right after the stream starts.

## Low latency

Settings → Video → **Low latency** (off by default). Twitch lists its newest
segments as `#EXT-X-TWITCH-PREFETCH` lines and claims 5 s segments while
sending ~2 s ones. Apple's player ignores the prefetch lines and keeps a
margin of three segment lengths, so it stays several seconds behind. With low
latency on, the local playlist server turns the first prefetch line into a
normal segment and sets the stated segment length to the real one, the same
rewrite upstream's player plugin does on Android.

Once a prefetch segment is complete, Twitch lists the same bytes under a new
URL. AVPlayer, which already played the prefetch URL as that segment, then
sees the segment's URL change and jumps (a frame from ahead, then back). The
server therefore keeps listing the prefetch URL for that sequence number
(`PrefetchPinner`).

It works with or without ad blocking (whitelisted channels too). Toggling it
reloads the playing stream. The trade-off is the same as Twitch's own low
latency mode: a smaller buffer, so more rebuffering on weak connections.

## Diagnostics

Settings → **Diagnostics** keeps a log (last 4,000 lines, survives restarts)
of:

- ad proxy: configured proxies, Usher time and country, first fetch of each
  quality playlist (proxy or direct), slow/failed fetches, detected ads and
  replacements, proxy test results;
- low latency: prefetch segments listed, new target duration, and playlist
  anomalies that cause jumps (media sequence going back, the promoted
  prefetch segment replaced or arriving at another position), with a
  per-quality summary every minute;
- player: time to first playback, quality switch time, stalls and their
  length, errors, refreshes, latency to live every 30 s;
- upstream's player/stream debug messages and uncaught app errors.

URL query strings (playback tokens and signatures) and proxy passwords are
removed from every line.

Getting the log off the phone:

- **Copy log** on the Diagnostics page, then paste it anywhere, or
- the file `frosty-diagnostics.log` in Files → On My iPhone → Frosty, or
- iTunes (Windows) / Finder (Mac): the device → File Sharing → Frosty.
- **Upload to GitHub** (below), so nothing has to be copied at all.

### Upload to GitHub

Each app launch's log can be uploaded to a private GitHub repository, one
file per launch (`logs/<date>/<time>-<build>.log`), replaced as it grows:
every 5 minutes while there are new lines and whenever the app goes to the
background. Uploading itself logs nothing except failures.

Setup, once:

1. Create a private repository, e.g. `<you>/frosty-diagnostics` (the
   default the app suggests, taken from the update feed's owner).
2. Create a fine-grained token at
   <https://github.com/settings/personal-access-tokens/new>: *Only select
   repositories* → that repository; *Repository permissions* → *Contents:
   Read and write*. Nothing else.
3. Settings → Diagnostics → **Access token**: paste it (kept in the iOS
   keychain, never in the build), check **Repository**, turn on **Upload
   automatically**. **Upload now** tests it.

Reading the logs on a computer:

```sh
gh api repos/<you>/frosty-diagnostics/contents/logs --jq '.[].name'
gh api repos/<you>/frosty-diagnostics/contents/logs/<date> --jq '.[].name'
gh api -H 'Accept: application/vnd.github.raw' repos/<you>/frosty-diagnostics/contents/logs/<date>/<file>
```

or `git clone` / `git pull` the repository.

## Videos (VODs)

Unlike the rest of this page, this works on **Android and iOS**, with
either player setting: videos always play in the native player.

- **Where**: chat menu (⋯) → **Videos**, or **Past broadcasts** on the
  player of an offline channel. Tabs for past broadcasts, highlights and
  uploads. A lock marks videos Twitch restricts (e.g. sub-only). The
  past-broadcasts tab is merged with the [vodvod.top](https://vodvod.top)
  index, so broadcasts Twitch no longer lists — hidden or sub-only — show
  up too, badged with an eye-off icon.
- **How**: the list comes from Helix `GET /videos`. Playback first tries a
  direct CloudFront playlist, built from a hash of the stream's login,
  broadcast ID and start time — no token, and the only source for hidden
  VODs. When the CDN can't serve it (uploads, or an unresolvable stream),
  playback falls back to a GQL VOD access token (`videoPlaybackAccessToken`)
  and Usher's `/vod/<id>.m3u8`, the same way the live player loads streams.
  On that path, sub-only videos play if your Twitch web login is linked and
  you are subscribed; otherwise they show a "subscribers only" message.
- **Controls**: Frosty's own overlay, styled like the live player's (tap to
  show, fades after 5 s): play/pause, 10-second skips, a seek bar with the
  buffered range, time, rotate, and on iOS picture-in-picture and AirPlay
  (`lib/screens/channel/vods/vod_overlay.dart`). The gear opens the
  quality menu. The starting quality follows
  the live player's rules and shares the per-channel last-picked quality.
  On iOS a fixed quality loads as a new item, so the player seeks back to
  where it was after a switch.
- **Resume**: the position is saved every 10 s, on pause and on leaving.
  Under 30 s in, or within a minute of the end, the video starts over.
- **Ads**: none, and no proxy needed. Twitch doesn't build ads into VOD
  playlists (checked on a public VOD, December 2026); the website's player
  requests them separately, which is what uBlock blocks in a browser.

## Stream Rewind

iOS with the native player only. Go back in a live stream while chat stays
live.

- **Where**: in the live player's overlay, once Frosty has found the
  broadcast's recording (channels that don't save past broadcasts have
  none, so neither shows):
  - a **timeline bar** under the bottom row, from the start of the
    broadcast to now with the thumb at the live end. Drag it (the overlay
    stays up meanwhile; the label shows how far back) and let go to rewind
    to that point; within 10 s of the live end it stays live
    (`live_timeline_bar.dart`);
  - the **⟲30** button, 30 s back from what you're watching.
- **How**: Twitch writes a live broadcast's recording to its VOD CDN as
  the stream runs: an HLS EVENT playlist that grows every ~10 s, about
  8 s behind live, and covers the whole broadcast so far (checked on four
  live channels, December 2026). Its path is built like a hidden VOD's
  (see Videos above), from the broadcast ID and start second that GQL's
  `user.stream { id createdAt }` gives (Helix's stream object has no
  broadcast ID). The CDN path uses exactly GQL's start second; a few
  seconds either side are probed too. A miss is retried once after two
  minutes, in case the broadcast just started.
- **Playback**: the recording is played by the VOD player
  (`VodPlayerStore` with `liveRecordingUrl`). It loads muted and invisible
  over the live player while the live stream keeps playing, seeks to the
  point you rewound to (30 s plus the live delay back), and only then
  takes the live player's place and the live player pauses: one cut, no
  black gap. It sits in the channel screen's own player and overlay
  slots, so portrait, landscape, fullscreen and the screen's gestures
  (double tap for fullscreen, long press to hide the overlay) work as when
  live. The VOD controls replace the live ones, plus a fullscreen button in
  landscape; the time shows how far behind live you are, and **LIVE**
  drops the recording and reloads the live stream at the live edge. No
  ads: the recording has none.
- **Player**: AVPlayer treats a growing playlist as live, so the
  plugin fork's DVR mode (`setDvrPlayback`) makes it report position and
  the growing length, and keeps it from jumping to the live edge after a
  stall, backgrounding or a call. Android's player has no DVR mode, so
  Stream Rewind is iOS-only.
- **Code**: `lib/screens/channel/rewind/` (`RewindStore`, `RewindVideo`,
  `RewindOverlay`),
  `getLiveBroadcast` in `lib/apis/twitch_gql_api.dart`,
  `liveCdnProbeTimestamps` in `lib/utils/vod_discovery.dart`, and small
  `Fork:` edits in `channel.dart` and `video_overlay.dart`.

## Building locally

Follow the README's development setup, then:

- Run with `ALLOW_DEBUG_SIGNED_RELEASE=1` set unless you have a
  `key.properties`: Gradle evaluates the release signing config even for
  debug builds and stops without it.
- An Android emulator is fine for VODs and the shared UI. Ad blocking, low
  latency, instant quality switches and diagnostics need iOS (a Mac with an
  iPhone or simulator), or a SideStore build.
- On Windows, if the project and the pub cache are on different drives, set
  `kotlin.incremental=false` in `~/.gradle/gradle.properties`; otherwise
  Kotlin fails with "this and base files have different roots".

## Keeping up with upstream

The SideStore workflow merges each new upstream Frosty release into `main`
(and the player fork merges upstream's player branch daily). Conflicts open
an issue (Frosty) or fail the run (player); see [SIDESTORE.md](SIDESTORE.md).
Fork code lives mostly in new files to keep merges clean; changes to
upstream files are small and marked with `Fork:` comments where they aren't
self-explanatory.
