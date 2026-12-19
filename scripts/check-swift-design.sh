#!/bin/bash
# Use the SwiftParser and SwiftSyntax shipped with the compiler, like the
# toolchain's formatter. Nothing is linked into the apps or added to SwiftPM.
set -euo pipefail
cd "$(dirname "$0")/.."
host="$(swiftc -print-target-info | python3 -c 'import json,sys; print(json.load(sys.stdin)["paths"]["runtimeResourcePath"])')/host"
git ls-files -z -- 'Sources/*.swift' 'App/*.swift' ':!App/Blurt/BlurtUITests' \
  ':!App/BlurtiOS/BlurtiOSTests' ':!App/BlurtiOS/BlurtiOSProbe' \
  | swift -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" scripts/check-swift-design.swift "$@"
