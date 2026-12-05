#!/usr/bin/env python3
"""Writes the "What's new" text for a SideStore build.

Lists what changed since the previous `sidestore-*` build, from the fork's
own commits on main (first parent only, so merged upstream history isn't
dumped into the notes):

* `Release-note: ...` trailers in commit messages are used as-is (a commit
  can have several; like other git trailers they go in the message's last
  paragraph, e.g. next to Co-Authored-By). This is how user-facing notes
  are written.
* Commits without a trailer that change app code (lib/, ios/, assets/)
  fall back to their subject line. Commits that only touch docs, CI or
  tests are left out.
* The bot's "Update native video player fork" commits become one line.
* "Merge upstream vX" commits become an "Upstream Frosty vX" section,
  filled from upstream's release notes when --upstream-notes is given.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys

APP_PATHS = ("lib/", "ios/", "assets/", "pubspec.yaml")
PLAYER_BUMP = "Update native video player fork"
MAX_UPSTREAM_LINES = 12


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args], check=True, capture_output=True, text=True
    ).stdout.strip()


def previous_build_tag(head: str) -> str | None:
    """Newest sidestore-* tag reachable from head, excluding head itself."""
    head_sha = git("rev-parse", head)
    tags = git("tag", "--list", "sidestore-*", "--merged", head).split()
    best: tuple[int, str] | None = None
    for tag in tags:
        if git("rev-list", "-n", "1", tag) == head_sha:
            continue
        match = re.fullmatch(r"sidestore-(\d+)", tag)
        if match and (best is None or int(match.group(1)) > best[0]):
            best = (int(match.group(1)), tag)
    return best[1] if best else None


def commit_entries(since: str | None, head: str):
    rev_range = f"{since}..{head}" if since else head
    args = ["log", "--first-parent", "--reverse", "--format=%H", rev_range]
    if since is None:
        args.insert(1, "-n30")
    for sha in git(*args).split():
        subject = git("log", "-1", "--format=%s", sha)
        trailers = git(
            "log", "-1", "--format=%(trailers:key=Release-note,valueonly)", sha
        )
        notes = [line.strip() for line in trailers.splitlines() if line.strip()]
        parents = git("log", "-1", "--format=%P", sha).split()
        files = git(
            "diff-tree", "--no-commit-id", "--name-only", "-r", parents[0], sha
        ).splitlines() if parents else []
        yield subject, notes, len(parents) > 1, files


def build_notes(since: str | None, head: str, upstream_notes: str) -> str:
    changes: list[str] = []
    upstream_tags: list[str] = []
    player_updated = False
    for subject, notes, is_merge, files in commit_entries(since, head):
        merge = re.match(r"Merge upstream (\S+)", subject)
        if is_merge and merge:
            upstream_tags.append(merge.group(1))
        elif subject == PLAYER_BUMP:
            player_updated = True
        elif notes:
            changes.extend(notes)
        elif any(f.startswith(APP_PATHS) for f in files):
            changes.append(subject)

    sections: list[str] = []
    if changes:
        sections.append("\n".join(f"• {c}" for c in dict.fromkeys(changes)))
    if player_updated:
        sections.append("• Video player updated from upstream")
    if upstream_tags:
        lines = [
            line.strip()
            for line in upstream_notes.splitlines()
            if line.strip().startswith(("- ", "* ", "• "))
        ][:MAX_UPSTREAM_LINES]
        body = "\n".join(
            "• " + re.sub(r"\s*\(by @[^)]*\)", "", line.lstrip("-*• ").strip())
            for line in lines
        )
        heading = f"Upstream Frosty {upstream_tags[-1]}"
        sections.append(f"{heading}:\n{body}" if body else heading)
    return "\n\n".join(sections) or "Rebuild with no app changes."


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--head", default="HEAD")
    parser.add_argument("--since", help="Defaults to the previous build tag")
    parser.add_argument(
        "--upstream-notes-file", help="Upstream release notes (markdown)"
    )
    args = parser.parse_args()
    since = args.since or previous_build_tag(args.head)
    upstream_notes = ""
    if args.upstream_notes_file:
        with open(args.upstream_notes_file, encoding="utf-8") as f:
            upstream_notes = f.read()
    sys.stdout.write(build_notes(since, args.head, upstream_notes) + "\n")


if __name__ == "__main__":
    main()
