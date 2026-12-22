#!/bin/bash
# Deliberately uploads only when run by the maintainer with their Keychain profile.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-}"
build="${2:-}"
if (( $# != 2 )) || ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]; then
  echo 'Uso: scripts/release.sh X.Y.Z NÚMERO_DO_BUILD' >&2; exit 2
fi
: "${HEALTHCHECK_BUNDLE_ID:?Defina o identificador definitivo do pacote}"
: "${DEVELOPER_ID_APPLICATION:?Defina a identidade Developer ID Application do Chaves}"
: "${NOTARY_PROFILE:?Defina o perfil do notarytool no Chaves}"
[[ "$HEALTHCHECK_BUNDLE_ID" != local.* ]] || { echo 'Escolha um bundle ID definitivo, não local.*' >&2; exit 2; }
[[ "$DEVELOPER_ID_APPLICATION" == 'Developer ID Application: '* ]] || {
  echo 'A assinatura exige um certificado Developer ID Application, não Apple Development.' >&2; exit 2;
}
/usr/bin/xcrun --find notarytool >/dev/null
/usr/bin/xcrun --find stapler >/dev/null
dest="$root/dist/releases/$version"
mkdir -p "$root/dist/releases"
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "A versão já existe: $dest" >&2; exit 1; }
work="$(mktemp -d "$root/dist/releases/.release-$version.XXXXXX")"
trap 'if [[ -d "$work" ]]; then printf "Artefatos de diagnóstico: %s\n" "$work" >&2; fi' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
app="$work/HealthCheck.app"
dmg="$work/HealthCheck-$version.dmg"
"$root/scripts/build-app.sh" "$version" "$build" "$app"
# Inside out: Apple refuses the app if the widget inside it still has the local signature.
/usr/bin/codesign --force --sign "$DEVELOPER_ID_APPLICATION" --options runtime --timestamp --entitlements "$root/distribution/Widget.entitlements" "$app/Contents/PlugIns/HealthCheckWidget.appex"
/usr/bin/codesign --force --sign "$DEVELOPER_ID_APPLICATION" --options runtime --timestamp --entitlements "$root/distribution/Release.entitlements" "$app"
/usr/bin/codesign --verify --strict "$app"
"$root/scripts/make-dmg.sh" "$app" "$dmg"
/usr/bin/codesign --force --sign "$DEVELOPER_ID_APPLICATION" --timestamp --identifier "$HEALTHCHECK_BUNDLE_ID.dmg" "$dmg"
/usr/bin/codesign --verify --strict "$dmg"

submission="$work/notary-submission.json"
if /usr/bin/xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json >"$submission"; then
  status="$(/usr/bin/plutil -extract status raw -o - "$submission" 2>/dev/null || true)"
else
  status=''
fi
if [[ "$status" != Accepted ]]; then
  cat "$submission" >&2
  id="$(/usr/bin/plutil -extract id raw -o - "$submission" 2>/dev/null || true)"
  if [[ -n "$id" ]]; then
    /usr/bin/xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" "$work/notary-log.json" || true
  fi
  echo 'A Apple não confirmou a notarização. Não distribua este DMG.' >&2
  exit 1
fi
cat "$submission"
/usr/bin/xcrun stapler staple "$dmg"
/usr/bin/xcrun stapler validate "$dmg"
/usr/bin/codesign --verify --strict "$dmg"
/usr/bin/spctl --assess --type open --context context:primary-signature --verbose "$dmg"
(cd "$work" && /usr/bin/shasum -a 256 "HealthCheck-$version.dmg" > SHA256SUMS)
# Only the DMG carries the stapled ticket; do not package the raw app separately.
rm -rf "$app"
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "A versão já existe: $dest" >&2; exit 1; }
mv "$work" "$dest"
printf 'DMG assinado e notarizado: %s/HealthCheck-%s.dmg\n' "$dest" "$version"
