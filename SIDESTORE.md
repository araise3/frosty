# Sideloading this fork with SideStore / AltStore

This fork adds proxy-based ad blocking, instant quality switches, a low
latency mode and diagnostics (iOS native player) to
[Frosty](https://github.com/tommyxchow/frosty); see [FORK.md](FORK.md). It
isn't on the App Store; GitHub Actions builds it and publishes an
AltStore/SideStore source, so the app still gets updates.

## How updates work

`.github/workflows/sidestore.yml` runs daily (and on pushes to `main`):

1. Merges the latest upstream Frosty release into `main`, runs `flutter analyze`
   and `flutter test`, then pushes. If the merge conflicts with the fork's
   changes it opens an issue instead.
2. Builds an unsigned IPA on a macOS runner and attaches it to a GitHub
   release (`sidestore-<build>`).
3. Updates `source.json` on the `altstore` branch. SideStore/AltStore read it
   and offer the update; the app also shows an "Update available" snackbar.

## One-time setup

1. Fork must be **public**: SideStore downloads the feed and IPA without
   GitHub credentials. (Frosty is AGPL-3.0, so publishing the fork's source is
   expected anyway.)
2. Repository secrets (Settings → Secrets and variables → Actions):
   - `CLIENT_ID`, `SECRET` — your Twitch application
     (dev.twitch.tv/console). They are compiled into the IPA, as in upstream's
     own release builds, so anyone with the IPA can extract them.
   - `SYNC_TOKEN` (optional) — a personal access token with `repo` and
     `workflow` scopes. Needed only when an upstream release edits files in
     `.github/workflows`; the default token may not push those.
3. Enable Actions on the fork, and disable upstream's release workflows, which
   need upstream's signing secrets: `gh-release.yml`, `store-release.yml`,
   `release-dryrun.yml`.
4. Run **SideStore build** once from the Actions tab.
5. In SideStore (or AltStore): Sources → **+** →
   `https://raw.githubusercontent.com/<owner>/<repo>/altstore/source.json`,
   then install Frosty from that source.

## Notes

- With a free Apple ID, apps must be re-signed every 7 days. SideStore does
  this on the device; AltStore needs AltServer on a computer on the same Wi-Fi.
  Free accounts can have at most 3 sideloaded apps.
- Version numbers: SideStore only offers an update when the version string
  increases (it ignores the build number), so builds are numbered
  `<upstream major>.<minor>.<upstream patch × 1000 + build>`, e.g. upstream
  5.2.0 build 9 → 5.2.9, upstream 5.2.1 build 12 → 5.2.1012. The release
  notes name the upstream version.
- The bundle ID is `com.frostyfork.frosty` (SideStore/AltStore may append your
  team ID when signing).
- The video player is git-pinned to
  [araise3/flutter-native-video-player](https://github.com/araise3/flutter-native-video-player)
  (`frosty-patches`), which loads fixed qualities directly on iOS so
  switching is instant and the quality stays locked. That fork's own
  workflow merges upstream's `frosty-patches` daily (05:00 UTC; a conflict
  fails the run), and the SideStore workflow bumps `pubspec.lock` to its
  newest commit.
- SideStore/AltStore open the app through a `sidestore-<bundle id>://` link
  after a refresh; the app ignores those links instead of treating them as
  channel links.
- Firebase collection is off: `firebase_options.dart` still points at
  upstream's Firebase project, and this build must not report into it.
