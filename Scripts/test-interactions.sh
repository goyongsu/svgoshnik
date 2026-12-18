#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-interactions-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/Models.swift SVGoshnik/NounAsset.swift SVGoshnik/CollectionStore.swift Tests/InteractionsSmoke.swift -o "$WORK/interactions-smoke"
"$WORK/interactions-smoke"
