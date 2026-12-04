#!/bin/bash
# Build a standalone, locally signed macOS application bundle.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-0.1.0}"
build="${2:-1}"
bundle_id="${PULSO_BUNDLE_ID:-local.pulso.app}"
out="${3:-$root/dist/HealthCheck.app}"
if (( $# > 3 )) || ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ && "$bundle_id" =~ ^[[:alnum:]-]+(\.[[:alnum:]-]+)+$ && "$out" = *.app ]]; then
  printf '%s\n' 'Uso: scripts/build-app.sh [versão X.Y.Z] [build numérico] [destino.app]' >&2
  exit 2
fi
cd "$root"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
work="$(mktemp -d "$(dirname "$out")/.pulso-build.XXXXXX")"
cleanup() {
  if [[ -e "$work/previous.app" && ! -e "$out" ]]; then
    mv "$work/previous.app" "$out" || { echo "Pacote anterior preservado em $work/previous.app" >&2; return; }
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
app="$work/HealthCheck.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/HealthCheck.iconset"

# Defaults for distribution are universal and optimized. A local check can reuse the debug build.
config="${PULSO_CONFIGURATION:-release}"
arches=(arm64 x86_64)
if [[ "${PULSO_LOCAL_ARM64:-0}" == 1 ]]; then arches=(arm64); fi
for arch in "${arches[@]}"; do
  scratch="$root/dist/.swift-build-$arch"
  if [[ "$config" == debug && "${#arches[@]}" == 1 ]]; then scratch="$root/.build"; fi
  flags=(--scratch-path "$scratch" --configuration "$config" --arch "$arch" --product Pulso)
  if [[ "${PULSO_INCREMENTAL_RELEASE:-0}" == 1 ]]; then flags+=(-j 2 -Xswiftc -no-whole-module-optimization); fi
  swift build "${flags[@]}"
  bin="$(swift build "${flags[@]}" --show-bin-path)"
  cp "$bin/Pulso" "$work/Pulso-$arch"
done
if [[ "${#arches[@]}" == 1 ]]; then
  cp "$work/Pulso-arm64" "$app/Contents/MacOS/Pulso"
else
  /usr/bin/lipo -create "$work/Pulso-arm64" "$work/Pulso-x86_64" -output "$app/Contents/MacOS/Pulso"
fi
/usr/bin/lipo "$app/Contents/MacOS/Pulso" -verify_arch "${arches[@]}"
chmod 755 "$app/Contents/MacOS/Pulso"
icon="$root/distribution/HealthCheck.png"
for nominal in 16 32 128 256 512; do
  /usr/bin/sips -z "$nominal" "$nominal" "$icon" --out "$work/HealthCheck.iconset/icon_${nominal}x${nominal}.png" >/dev/null
  pixels=$((nominal * 2))
  /usr/bin/sips -z "$pixels" "$pixels" "$icon" --out "$work/HealthCheck.iconset/icon_${nominal}x${nominal}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$work/HealthCheck.iconset" -o "$app/Contents/Resources/HealthCheck.icns"

cp "$root/distribution/Info.plist" "$app/Contents/Info.plist"
cp "$root/scripts/tri_general.py" "$app/Contents/Resources/tri_general.py"
cp "$root/scripts/tri_server.py" "$app/Contents/Resources/tri_server.py"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$plist"
/usr/bin/plutil -lint "$plist"

# Desktop widget (WidgetKit extension), built straight with swiftc.
appex="$app/Contents/PlugIns/PulsoWidget.appex"
mkdir -p "$appex/Contents/MacOS" "$appex/Contents/Resources"
/usr/bin/sips -z 96 96 "$icon" --out "$appex/Contents/Resources/CheckupWidgetIcon.png" >/dev/null
sdk="$(xcrun --show-sdk-path --sdk macosx)"
widget_bins=()
for arch in "${arches[@]}"; do
  xcrun swiftc -parse-as-library -application-extension -O -target "$arch-apple-macos14.0" -sdk "$sdk" \
    -framework WidgetKit -framework SwiftUI -framework IOKit "$root/Widget/PulsoWidget.swift" "$root/Sources/Pulso/Shared/WidgetSnapshot.swift" "$root/Sources/Pulso/Shared/CPUTemperatureReader.swift" -o "$work/PulsoWidget-$arch"
  widget_bins+=("$work/PulsoWidget-$arch")
done
/usr/bin/lipo -create "${widget_bins[@]}" -output "$appex/Contents/MacOS/PulsoWidget"
wplist="$appex/Contents/Info.plist"
cat > "$wplist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
  <key>CFBundleDisplayName</key><string>HealthCheck</string>
  <key>CFBundleExecutable</key><string>PulsoWidget</string>
  <key>CFBundleIdentifier</key><string>$bundle_id.widget</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>PulsoWidget</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$wplist"
/usr/bin/codesign --force --sign - --entitlements "$root/distribution/Widget.entitlements" "$appex"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

if [[ -e "$out" ]]; then
  [[ -d "$out" && ! -L "$out" && -f "$out/Contents/Info.plist" ]] || {
    printf 'Recusando substituir um caminho que não é um bundle: %s\n' "$out" >&2; exit 1;
  }
  prior="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$out/Contents/Info.plist")"
  [[ "$prior" == Pulso ]] || { printf 'Recusando substituir um app que não é Pulso: %s\n' "$out" >&2; exit 1; }
  mv "$out" "$work/previous.app"
fi
mv "$app" "$out"
printf 'App local: %s\n' "$out"
