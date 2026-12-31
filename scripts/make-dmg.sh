#!/bin/bash
# Builds the installer: a window with the HealthCheck icon, its pulse as an arrow and the Aplicativos folder.
# Uso: scripts/make-dmg.sh [caminho/HealthCheck.app] [saída.dmg]
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:-$root/dist/HealthCheck.app}"
if [[ -x "$app/Contents/MacOS/HealthCheck" ]]; then
  version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist" 2>/dev/null || echo local)"
else
  version=local
fi
dmg="${2:-$root/dist/HealthCheck-$version.dmg}"
if (( $# > 2 )) || [[ "$(basename "$app")" != HealthCheck.app || "$dmg" != *.dmg || ! -x "$app/Contents/MacOS/HealthCheck" ]]; then
  echo 'Uso: scripts/make-dmg.sh [caminho/HealthCheck.app] [saída.dmg]' >&2
  exit 2
fi
[[ ! -e "$dmg" && ! -L "$dmg" ]] || { echo "Já existe: $dmg" >&2; exit 1; }
/usr/bin/codesign --verify --strict "$app"
mkdir -p "$(dirname "$dmg")"
work="$(mktemp -d "$(dirname "$dmg")/.healthcheck-dmg.XXXXXX")"
mounted=''
cleanup() {
  if [[ -n "$mounted" ]]; then /usr/bin/hdiutil detach "$mounted" -quiet -force || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

volume_name="HealthCheck"
mkdir -p "$work/volume/.background"
/usr/bin/ditto "$app" "$work/volume/HealthCheck.app"
ln -s /Applications "$work/volume/Aplicativos"
background=("$work/volume/.background/fundo.png")
# Without a Developer ID, macOS blocks the first launch: the window explains the way out.
if ! /usr/bin/codesign -dvv "$app" 2>&1 | grep -q '^Authority=Developer ID Application'; then background+=(--primeira-abertura); fi
/usr/bin/swift "$root/scripts/DrawDMGBackground.swift" "${background[@]}"
icns="$(find "$app/Contents/Resources" -maxdepth 1 -name '*.icns' | head -1)"
[[ -n "$icns" ]] && cp "$icns" "$work/volume/.VolumeIcon.icns"

# A writable image first, so Finder can store the window layout in it.
/usr/bin/hdiutil create -volname "$volume_name" -srcfolder "$work/volume" -fs HFS+ -format UDRW -ov "$work/rw.dmg" -quiet
mounted="$(/usr/bin/hdiutil attach "$work/rw.dmg" -readwrite -noverify -noautoopen | awk -F'\t' '/\/Volumes\//{print $NF; exit}')"
[[ -d "$mounted" ]] || { echo 'Não consegui montar a imagem temporária.' >&2; exit 1; }
volume_name="$(basename "$mounted")"
[[ -f "$mounted/.VolumeIcon.icns" && -x /usr/bin/SetFile ]] && /usr/bin/SetFile -a C "$mounted" || true

# Window layout. Needs Finder automation permission; without it the DMG still works, just without the layout.
if ! /usr/bin/osascript - "$volume_name" <<'APPLESCRIPT'
on run argv
  set volumeName to item 1 of argv
  tell application "Finder"
    tell disk volumeName
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set pathbar visible of container window to false
      set the bounds of container window to {160, 100, 920, 588}
      set viewOptions to the icon view options of container window
      set arrangement of viewOptions to not arranged
      set icon size of viewOptions to 144
      set text size of viewOptions to 13
      set background picture of viewOptions to file ".background:fundo.png"
      set position of item "HealthCheck.app" of container window to {200, 222}
      set position of item "Aplicativos" of container window to {560, 222}
      update without registering applications
      delay 1
      close
    end tell
  end tell
end run
APPLESCRIPT
then
  echo 'Aviso: o Finder não deixou arrumar a janela (permissão de Automação). O DMG funciona, só sem o fundo.' >&2
fi
# Anything written on the app after signing (even a Finder flag) makes macOS refuse it on other Macs.
/usr/bin/codesign --verify --strict --deep "$mounted/HealthCheck.app"
sync
/usr/bin/hdiutil detach "$mounted" -quiet
mounted=''

/usr/bin/hdiutil convert "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$work/final.dmg" -quiet
/usr/bin/hdiutil verify "$work/final.dmg" -quiet
# Hard link publishes the final output without replacing an existing path.
ln "$work/final.dmg" "$dmg"
printf 'DMG: %s\n' "$dmg"
