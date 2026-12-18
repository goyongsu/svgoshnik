#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/CollectionStore.swift SVGoshnik/NounAsset.swift Tests/CollectionsSmoke.swift -o "$WORK/collections-smoke"
"$WORK/collections-smoke"
