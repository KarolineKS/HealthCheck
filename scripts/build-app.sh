#!/bin/bash
# Build a standalone, locally signed macOS application bundle.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-0.1.0}"
build="${2:-1}"
bundle_id="${HEALTHCHECK_BUNDLE_ID:-io.github.karolineks.healthcheck}"
out="${3:-$root/dist/HealthCheck.app}"
if (( $# > 3 )) || ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ && "$bundle_id" =~ ^[[:alnum:]-]+(\.[[:alnum:]-]+)+$ && "$out" = *.app ]]; then
  printf '%s\n' 'Uso: scripts/build-app.sh [versão X.Y.Z] [build numérico] [destino.app]' >&2
  exit 2
fi
cd "$root"
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
work="$(mktemp -d "$(dirname "$out")/.healthcheck-build.XXXXXX")"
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

# Apple Silicon only: the Doc's model runs on MLX, which has no Intel version. The default is optimized, for
# distribution; HEALTHCHECK_CONFIGURATION=debug reuses the development build for a quick local check.
config="${HEALTHCHECK_CONFIGURATION:-release}"
scratch="$root/dist/.swift-build-arm64"
if [[ "$config" == debug ]]; then scratch="$root/.build"; fi
flags=(--scratch-path "$scratch" --configuration "$config" --arch arm64 --product HealthCheck)
# Keeps the folders of whoever builds out of the app that goes to other people.
if [[ "$config" != debug ]]; then
  flags+=(-Xcc "-ffile-prefix-map=$root=." -Xcxx "-ffile-prefix-map=$root=." -Xswiftc -file-prefix-map -Xswiftc "$root=.")
fi
if [[ "${HEALTHCHECK_INCREMENTAL_RELEASE:-0}" == 1 ]]; then flags+=(-j 2 -Xswiftc -no-whole-module-optimization); fi
swift build "${flags[@]}"
bin="$(swift build "${flags[@]}" --show-bin-path)"
cp "$bin/HealthCheck" "$app/Contents/MacOS/HealthCheck"
/usr/bin/strip -S -x "$app/Contents/MacOS/HealthCheck"
# The Doc's code for the graphics chip. Without it the Doc can't start.
gpu="$bin/mlx-swift_Cmlx.bundle"
[[ -n "$(find "$gpu" -name default.metallib 2>/dev/null)" ]] || {
  echo 'Faltou o código de GPU do MLX. Instale o componente do Xcode: xcodebuild -downloadComponent MetalToolchain' >&2; exit 1;
}
/usr/bin/ditto "$gpu" "$app/Contents/Resources/mlx-swift_Cmlx.bundle"
# The updater. Its XPC services only serve sandboxed apps, and headers only serve who compiles.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
/usr/bin/ditto "$bin/Sparkle.framework" "$sparkle"
rm -rf "$sparkle"/{XPCServices,Headers,PrivateHeaders,Modules} "$sparkle"/Versions/B/{XPCServices,Headers,PrivateHeaders,Modules}
# Swift's compatibility library: macOS 14 and 15 don't have it, and without it the app doesn't open there.
toolchain="$(dirname "$(dirname "$(xcrun --find swiftc)")")"
main="$app/Contents/MacOS/HealthCheck"
/usr/bin/otool -L "$main" | /usr/bin/awk '$1 ~ /^@rpath\/libswift.*\.dylib$/ {print substr($1, 8)}' | while IFS= read -r library; do
  source="$(find "$toolchain/lib" -path "*/macosx/$library" -type f | LC_ALL=C sort | tail -1)"
  [[ -n "$source" ]] || { echo "Não achei $library no Xcode." >&2; exit 1; }
  cp "$source" "$app/Contents/Frameworks/$library"
  chmod 755 "$app/Contents/Frameworks/$library"
done
# Search paths of this Mac's Xcode would hide a missing library here and break the app on other Macs.
rpaths() { /usr/bin/otool -l "$main" | /usr/bin/awk '/LC_RPATH/ {found = 1} found && $1 == "path" {print $2; found = 0}'; }
rpaths | while IFS= read -r path; do
  case "$path" in /usr/lib/swift|@*) ;; *) /usr/bin/install_name_tool -delete_rpath "$path" "$main" ;; esac
done
/usr/bin/otool -L "$main" | /usr/bin/awk '$1 ~ /^@rpath\// {print substr($1, 8)}' | while IFS= read -r library; do
  [[ -e "$app/Contents/Frameworks/$library" ]] || { echo "O app precisa de $library e ela não foi incluída." >&2; exit 1; }
done
# Licences of the open source pieces that go inside the app.
{
  printf 'O HealthCheck inclui estes projetos de código aberto.\n'
  find "$scratch/checkouts" \( -iname 'LICENSE*' -o -iname 'NOTICE*' -o -iname 'ACKNOWLEDGMENTS*' \) -type f | LC_ALL=C sort | while IFS= read -r file; do
    printf '\n\n===== %s =====\n\n' "${file#"$scratch/checkouts/"}"
    cat "$file"
  done
  printf '\n\n===== Sparkle/LICENSE =====\n\n'
  cat "$scratch/artifacts/sparkle/Sparkle/LICENSE"
} > "$app/Contents/Resources/Licencas.txt"
/usr/bin/lipo "$app/Contents/MacOS/HealthCheck" -verify_arch arm64
chmod 755 "$app/Contents/MacOS/HealthCheck"
icon="$root/distribution/HealthCheck.png"
for nominal in 16 32 128 256 512; do
  /usr/bin/sips -z "$nominal" "$nominal" "$icon" --out "$work/HealthCheck.iconset/icon_${nominal}x${nominal}.png" >/dev/null
  pixels=$((nominal * 2))
  /usr/bin/sips -z "$pixels" "$pixels" "$icon" --out "$work/HealthCheck.iconset/icon_${nominal}x${nominal}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$work/HealthCheck.iconset" -o "$app/Contents/Resources/HealthCheck.icns"

cp "$root/distribution/Info.plist" "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$plist"
/usr/bin/plutil -lint "$plist"

# Desktop widget (WidgetKit extension), built straight with swiftc.
appex="$app/Contents/PlugIns/HealthCheckWidget.appex"
mkdir -p "$appex/Contents/MacOS" "$appex/Contents/Resources"
/usr/bin/sips -z 96 96 "$icon" --out "$appex/Contents/Resources/CheckupWidgetIcon.png" >/dev/null
sdk="$(xcrun --show-sdk-path --sdk macosx)"
xcrun swiftc -parse-as-library -application-extension -O -target arm64-apple-macos14.0 -sdk "$sdk" \
  -framework WidgetKit -framework SwiftUI -framework IOKit "$root/Widget/HealthCheckWidget.swift" "$root/Sources/HealthCheck/Shared/WidgetSnapshot.swift" "$root/Sources/HealthCheck/Shared/CPUTemperatureReader.swift" -o "$appex/Contents/MacOS/HealthCheckWidget"
wplist="$appex/Contents/Info.plist"
cat > "$wplist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
  <key>CFBundleDisplayName</key><string>HealthCheck</string>
  <key>CFBundleExecutable</key><string>HealthCheckWidget</string>
  <key>CFBundleIdentifier</key><string>$bundle_id.widget</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>HealthCheckWidget</string>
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
"$root/scripts/sign-app.sh" "$app"

if [[ -e "$out" ]]; then
  [[ -d "$out" && ! -L "$out" && -f "$out/Contents/Info.plist" ]] || {
    printf 'Recusando substituir um caminho que não é um bundle: %s\n' "$out" >&2; exit 1;
  }
  prior="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$out/Contents/Info.plist")"
  [[ "$prior" == HealthCheck || "$prior" == Pulso ]] || { printf 'Recusando substituir um app que não é HealthCheck: %s\n' "$out" >&2; exit 1; }
  mv "$out" "$work/previous.app"
fi
mv "$app" "$out"
printf 'App local: %s\n' "$out"
