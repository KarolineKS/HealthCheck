#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:-$root/dist/HealthCheck.app}"
dmg="${2:-$root/dist/HealthCheck-local.dmg}"
if (( $# > 2 )) || [[ "$(basename "$app")" != HealthCheck.app || "$dmg" != *.dmg || ! -x "$app/Contents/MacOS/Pulso" ]]; then
  echo 'Uso: scripts/make-dmg.sh [caminho/HealthCheck.app] [saída.dmg]' >&2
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
/usr/bin/ditto "$app" "$work/volume/HealthCheck.app"
ln -s /Applications "$work/volume/Applications"
/usr/bin/hdiutil create -volname HealthCheck -srcfolder "$work/volume" -format UDZO -ov "$work/HealthCheck.dmg"
/usr/bin/hdiutil verify "$work/HealthCheck.dmg"
# Hard link publishes the final output without replacing an existing path.
ln "$work/HealthCheck.dmg" "$dmg"
printf 'DMG: %s\n' "$dmg"
