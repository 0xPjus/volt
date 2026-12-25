#!/bin/bash
# Checks Volt's logic: sensor values, sums, words, layout. Needs only a Swift compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
${SWIFTC:-swiftc} -swift-version 5 -parse-as-library \
  Sources/SMCValue.swift Sources/PowerFlow.swift Sources/ChargeWatch.swift Sources/PowerWords.swift Sources/BatteryDetails.swift \
  Sources/BatteryHealth.swift Sources/AppEnergy.swift Sources/FlowLayout.swift \
  Tests/LogicTests.swift -o "$OUT/tests"
"$OUT/tests"
