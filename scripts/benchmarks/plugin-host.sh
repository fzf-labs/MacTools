#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
products="${1:-$repo_root/build/DerivedDataTests/Build/Products/Debug}"
app="$products/MacTools Dev.app/Contents"
host_library="$app/MacOS/MacTools Dev.debug.dylib"
if [[ ! -f "$host_library" ]]; then
    echo "Build the Debug XCTest host with make test first, or pass its Debug products directory." >&2
    exit 1
fi

output="$(mktemp -d "${TMPDIR:-/tmp}/mactools-plugin-host-benchmark.XXXXXX")"
trap 'rm -rf "$output"' EXIT
xcrun swiftc -parse-as-library -I "$products" -F "$products" -F "$app/Frameworks" \
    -I "$repo_root/Sources/Core/MultitouchSupport" \
    "$repo_root/scripts/benchmarks/plugin-host.swift" "$host_library" -framework MacToolsPluginKit \
    -Xlinker -rpath -Xlinker "$app/MacOS" -Xlinker -rpath -Xlinker "$app/Frameworks" \
    -o "$output/plugin-host-benchmark"
"$output/plugin-host-benchmark"
