#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik-profiles-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 SVGoshnik/Models.swift SVGoshnik/NounAsset.swift SVGoshnik/CollectionStore.swift SVGoshnik/OptimizationProfiles.swift Tests/ProfilesSmoke.swift -o "$WORK/profiles-smoke"
"$WORK/profiles-smoke"
