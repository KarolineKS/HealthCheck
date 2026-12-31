#!/bin/bash
# Signs the app from the inside out: Sparkle's helpers, the widget and then the app itself.
# Without an identity the signature is local (ad hoc). With one, it is ready for Apple's notarization.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="${1:-}" identity="${2:--}"
if (( $# < 1 || $# > 2 )) || [[ ! -d "$app/Contents/MacOS" ]]; then
  echo 'Uso: scripts/sign-app.sh caminho/HealthCheck.app ["Developer ID Application: …"]' >&2; exit 2
fi
flags=(--force --sign "$identity")
entitlements=()
if [[ "$identity" != - ]]; then
  flags+=(--options runtime --timestamp)
  entitlements=(--entitlements "$root/distribution/Release.entitlements")
fi
find "$app/Contents/Frameworks" -maxdepth 1 -name '*.dylib' -print0 | while IFS= read -r -d '' library; do
  /usr/bin/codesign "${flags[@]}" "$library"
done
sparkle="$app/Contents/Frameworks/Sparkle.framework"
/usr/bin/codesign "${flags[@]}" "$sparkle/Versions/B/Autoupdate"
/usr/bin/codesign "${flags[@]}" "$sparkle/Versions/B/Updater.app"
/usr/bin/codesign "${flags[@]}" "$sparkle"
/usr/bin/codesign "${flags[@]}" --entitlements "$root/distribution/Widget.entitlements" "$app/Contents/PlugIns/HealthCheckWidget.appex"
/usr/bin/codesign "${flags[@]}" ${entitlements[@]+"${entitlements[@]}"} "$app"
/usr/bin/codesign --verify --strict --deep "$app"
