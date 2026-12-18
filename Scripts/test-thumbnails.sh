#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-thumbnails.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/Models.swift SVGoshnik/NounAsset.swift SVGoshnik/CollectionStore.swift SVGoshnik/Preview.swift Tests/ThumbnailsSmoke.swift -o "$WORK/thumbnails-smoke"
"$WORK/thumbnails-smoke"
