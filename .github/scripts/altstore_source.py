#!/usr/bin/env python3
"""Adds a build to the AltStore/SideStore source feed (source.json).

Stdlib only. Reads the built app's Info.plist so the feed's bundle ID,
minimum iOS version and privacy permissions always match the IPA — AltStore
refuses to install an app whose permissions differ from what its source
declares.
"""

import argparse
import datetime
import json
import os
import plistlib

MAX_VERSIONS = 10


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True, help="source.json to update")
    parser.add_argument("--info-plist", required=True)
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--download-url", required=True)
    parser.add_argument("--source-url", required=True)
    parser.add_argument("--icon-url", required=True)
    parser.add_argument("--repo-url", required=True)
    parser.add_argument("--notes", default="")
    args = parser.parse_args()

    with open(args.info_plist, "rb") as f:
        info = plistlib.load(f)

    bundle_id = info["CFBundleIdentifier"]
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    privacy = {
        key: value
        for key, value in sorted(info.items())
        if key.startswith("NS") and key.endswith("UsageDescription")
    }

    if os.path.exists(args.source):
        with open(args.source, encoding="utf-8") as f:
            source = json.load(f)
    else:
        source = {}

    previous = source.get("apps", [{}])[0].get("versions", [])
    entry = {
        "version": version,
        "buildVersion": build,
        "date": datetime.datetime.now(datetime.timezone.utc).strftime(
            "%Y-%m-%dT%H:%M:%SZ"
        ),
        "localizedDescription": args.notes or f"Frosty {version} ({build})",
        "downloadURL": args.download_url,
        "size": os.path.getsize(args.ipa),
        "minOSVersion": info.get("MinimumOSVersion", "15.0"),
    }
    versions = [entry] + [
        v for v in previous if str(v.get("buildVersion")) != str(build)
    ]

    source = {
        "name": "Frosty (ad proxy fork)",
        "identifier": f"{bundle_id}.source",
        "sourceURL": args.source_url,
        "website": args.repo_url,
        "apps": [
            {
                "name": "Frosty",
                "bundleIdentifier": bundle_id,
                "developerName": "Frosty fork",
                "subtitle": "Twitch client with TTV LOL PRO-style ad proxy",
                "localizedDescription": (
                    "Unofficial build of Frosty (github.com/tommyxchow/frosty) "
                    "that routes stream playlists through an ad-free-country "
                    "proxy, like the TTV LOL PRO extension. Source: "
                    f"{args.repo_url}"
                ),
                "iconURL": args.icon_url,
                "tintColor": "#9146FF",
                "category": "entertainment",
                "versions": versions[:MAX_VERSIONS],
                "appPermissions": {"entitlements": [], "privacy": privacy},
            }
        ],
        "news": [],
    }

    with open(args.source, "w", encoding="utf-8") as f:
        json.dump(source, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"source.json: {bundle_id} {version} ({build}), {len(versions[:MAX_VERSIONS])} versions")


if __name__ == "__main__":
    main()
