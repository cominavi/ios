#!/usr/bin/env python3
"""Write ComiNavi/Resources/Licenses.json, the notices shown in Profile > Licenses.

Usage: Scripts/generate-licenses.py <SourcePackages directory>

Reads the license file of every package that ships in the app from the
resolved package checkouts, then adds the bundled assets and data that are
not packages. Run it after changing a package dependency.
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Packages linked into the app, by checkout folder. Build tools (the OpenAPI
# generator, Yams, OpenAPIKit, ArgumentParser) and Debug-only packages
# (DebugSwift) do not ship and are left out.
PACKAGES = [
    ("Alamofire", "Alamofire", "https://github.com/Alamofire/Alamofire"),
    ("AppAuth", "AppAuth-iOS", "https://github.com/openid/AppAuth-iOS"),
    ("App Check", "app-check", "https://github.com/google/app-check"),
    ("Automerge", "automerge-swift", "https://github.com/automerge/automerge-swift"),
    ("GoogleSignIn", "GoogleSignIn-iOS", "https://github.com/google/GoogleSignIn-iOS"),
    ("GoogleUtilities", "GoogleUtilities", "https://github.com/google/GoogleUtilities"),
    ("GRDB", "GRDB.swift", "https://github.com/groue/GRDB.swift"),
    ("GTMAppAuth", "GTMAppAuth", "https://github.com/google/GTMAppAuth"),
    ("GTMSessionFetcher", "gtm-session-fetcher", "https://github.com/google/gtm-session-fetcher"),
    ("GzipSwift", "GzipSwift", "https://github.com/1024jp/GzipSwift"),
    ("Interop for Google SDKs", "interop-ios-for-google-sdks", "https://github.com/google/interop-ios-for-google-sdks"),
    ("Kingfisher", "Kingfisher", "https://github.com/onevcat/Kingfisher"),
    ("MapLibre Native", "maplibre-gl-native-distribution", "https://github.com/maplibre/maplibre-native"),
    ("PostHog", "posthog-ios", "https://github.com/PostHog/posthog-ios"),
    ("Promises", "promises", "https://github.com/google/promises"),
    ("Sentry", "sentry-cocoa", "https://github.com/getsentry/sentry-cocoa"),
    ("Swift Algorithms", "swift-algorithms", "https://github.com/apple/swift-algorithms"),
    ("Swift Collections", "swift-collections", "https://github.com/apple/swift-collections"),
    ("Swift HTTP Types", "swift-http-types", "https://github.com/apple/swift-http-types"),
    ("Swift Numerics", "swift-numerics", "https://github.com/apple/swift-numerics"),
    ("Swift OpenAPI Runtime", "swift-openapi-runtime", "https://github.com/apple/swift-openapi-runtime"),
    ("Swift OpenAPI URLSession", "swift-openapi-urlsession", "https://github.com/apple/swift-openapi-urlsession"),
    ("SwifterSwift", "SwifterSwift", "https://github.com/SwifterSwift/SwifterSwift"),
    ("Toast", "toast-swift", "https://github.com/BastiaanJansen/toast-swift"),
]

LICENSE_FILES = ["LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING"]

EXTRAS = [
    {
        "name": "Lucide",
        "url": "https://lucide.dev",
        "license": "ISC",
        "file": "ComiNavi/Resources/LUCIDE_LICENSE.txt",
    },
    {
        "name": "Simple Icons",
        "url": "https://simpleicons.org",
        "license": "CC0 1.0",
        "text": "Simple Icons are released under CC0 1.0 Universal "
        "(https://creativecommons.org/publicdomain/zero/1.0/). "
        "The brand icons remain trademarks of their owners.",
    },
    {
        "name": "Noto Sans (map labels)",
        "url": "https://github.com/osm-americana/fontstack66",
        "license": "OFL 1.1",
        "file": "ComiNavi/Resources/MapGlyphs/NOTO_SANS_LICENSE.txt",
    },
    {
        "name": "OpenStreetMap",
        "url": "https://www.openstreetmap.org/copyright",
        "license": "ODbL 1.0",
        "text": "Walkways around Tokyo Big Sight: © OpenStreetMap contributors. "
        "The data is available under the Open Database License "
        "(https://opendatacommons.org/licenses/odbl/1-0/).",
    },
]


def license_name(text):
    head = text[:3000]
    if "Apache License" in head:
        return "Apache 2.0"
    if "Mozilla Public License" in head:
        return "MPL 2.0"
    if "ISC License" in head:
        return "ISC"
    if "Redistribution and use in source and binary forms" in head:
        return "BSD"
    if "Permission is hereby granted, free of charge" in head:
        return "MIT"
    return "License"


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    checkouts = os.path.join(sys.argv[1], "checkouts")
    notices = []
    for name, folder, url in PACKAGES:
        directory = os.path.join(checkouts, folder)
        path = next(
            (os.path.join(directory, f) for f in LICENSE_FILES if os.path.exists(os.path.join(directory, f))),
            None,
        )
        if path is None:
            sys.exit(f"No license file in {directory}")
        text = open(path, encoding="utf-8").read().strip()
        notices.append({"name": name, "url": url, "license": license_name(text), "text": text})
    for extra in EXTRAS:
        text = extra.get("text")
        if "file" in extra:
            text = open(os.path.join(ROOT, extra["file"]), encoding="utf-8").read().strip()
        notices.append({"name": extra["name"], "url": extra["url"], "license": extra["license"], "text": text})
    notices.sort(key=lambda notice: notice["name"].lower())
    output = os.path.join(ROOT, "ComiNavi/Resources/Licenses.json")
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(notices, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
    print(f"{output}: {len(notices)} notices")


if __name__ == "__main__":
    main()
