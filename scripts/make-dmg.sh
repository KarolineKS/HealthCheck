#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:-$root/dist/Cortex.app}"
dmg="${2:-$root/dist/Cortex-local.dmg}"
if (( $# > 2 )) || [[ "$(basename "$app")" != Cortex.app || "$dmg" != *.dmg || ! -x "$app/Contents/MacOS/Pulso" ]]; then
  echo 'Uso: scripts/make-dmg.sh [caminho/Cortex.app] [saída.dmg]' >&2
  exit 2
fi
[[ ! -e "$dmg" && ! -L "$dmg" ]] || { echo "Já existe: $dmg" >&2; exit 1; }
/usr/bin/codesign --verify --strict "$app"
mkdir -p "$(dirname "$dmg")"
work="$(mktemp -d "$(dirname "$dmg")/.pulso-dmg.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir "$work/volume"
/usr/bin/ditto "$app" "$work/volume/Cortex.app"
ln -s /Applications "$work/volume/Applications"
/usr/bin/hdiutil create -volname Cortex -srcfolder "$work/volume" -format UDZO -ov "$work/Cortex.dmg"
/usr/bin/hdiutil verify "$work/Cortex.dmg"
# Hard link publishes the final output without replacing an existing path.
ln "$work/Cortex.dmg" "$dmg"
printf 'DMG: %s\n' "$dmg"
