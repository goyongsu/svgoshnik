#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-noun-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/Models.swift SVGoshnik/CollectionStore.swift SVGoshnik/NounAsset.swift SVGoshnik/NounAPI.swift Tests/NounProjectSmoke.swift -o "$WORK/noun-smoke"
"$WORK/noun-smoke"
