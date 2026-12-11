# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@../AGENTS.md

## This fork

This checkout is the araise3/frosty fork, sideloaded on iPhone via SideStore. `AGENTS.md` and the lines above this section are upstream's and get merged from upstream releases. Put fork-only notes in this section or in `FORK.md`, not in `AGENTS.md`.

- `FORK.md` lists what the fork changes and where the code is. `SIDESTORE.md` covers the build and update pipeline. Keep `FORK.md` current when fork features change.
- Fork code lives in new files where possible. Keep edits to upstream files small and mark them with `Fork:` comments, so upstream merges stay clean.
- Commits that change app behaviour get user-facing `Release-note: ...` trailers in the last paragraph. `.github/scripts/release_notes.py` builds SideStore's "What's new" from them. Pushes to `main` that touch `lib/`, `ios/`, `assets/` or `pubspec.*` start a SideStore build; add `[skip ci]` to skip one.
- Ad blocking, low latency and the other player features are iOS-only (`Platform.isIOS` gates). Android and its emulator only exercise VODs and the shared UI.

## Running locally

- Without `key.properties`, `flutter run` fails even in debug, because Gradle evaluates the release signing config. Set `ALLOW_DEBUG_SIGNED_RELEASE=1` in the environment (PowerShell: `$env:ALLOW_DEBUG_SIGNED_RELEASE = '1'`).
- Twitch data needs `.env` (`CLIENT_ID`, `SECRET`): `flutter run --dart-define-from-file=.env`.
- If the project and the pub cache are on different drives (Windows), Kotlin incremental compilation fails with "this and base files have different roots". Fix: `kotlin.incremental=false` in `~/.gradle/gradle.properties`.
