#!/bin/bash
# Packs the app from build.sh into build/Volt.dmg. Needs dmgbuild (pip install dmgbuild).
set -euo pipefail
cd "$(dirname "$0")/.."
rm -f "build/Volt.dmg"
dmgbuild -s Scripts/dmg/settings.py "Volt" "build/Volt.dmg"
(cd build && shasum -a 256 "Volt.dmg" > "Volt.dmg.sha256")
