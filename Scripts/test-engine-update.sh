#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-update-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/Models.swift SVGoshnik/CollectionStore.swift SVGoshnik/NounAsset.swift SVGoshnik/EngineUpdateStore.swift SVGoshnik/EngineUpdateClient.swift Tests/EngineUpdateSmoke.swift -o "$WORK/update-smoke"
"$WORK/update-smoke"
