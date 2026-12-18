#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-app-update.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/AppReleaseService.swift SVGoshnik/AppUpdateDownload.swift Tests/AppUpdateSmoke.swift -o "$WORK/app-update-smoke"
"$WORK/app-update-smoke"
