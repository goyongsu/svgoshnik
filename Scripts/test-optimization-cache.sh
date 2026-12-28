#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-cache-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/CollectionStore.swift SVGoshnik/NounAsset.swift Tests/OptimizationCacheSmoke.swift -o "$WORK/cache-smoke"
"$WORK/cache-smoke"
