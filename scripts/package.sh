#!/bin/bash
# Prepares a version to publish without an Apple Developer account: app, DMG, signed appcast and checksums.
# It publishes nothing. For a notarized version, use release.sh.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-}" build="${2:-}"
if (( $# != 2 )) || ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]]; then
  echo 'Uso: scripts/package.sh X.Y.Z NÚMERO_DO_BUILD (sempre maior que o da versão anterior)' >&2; exit 2
fi
dest="$root/dist/releases/$version"
[[ ! -e "$dest" ]] || { echo "A versão já existe: $dest" >&2; exit 1; }
mkdir -p "$root/dist/releases"
work="$(mktemp -d "$root/dist/releases/.package-$version.XXXXXX")"
trap 'rm -rf "$work"' EXIT
"$root/scripts/build-app.sh" "$version" "$build" "$work/HealthCheck.app"
"$root/scripts/make-dmg.sh" "$work/HealthCheck.app" "$work/HealthCheck-$version.dmg"
"$root/scripts/make-appcast.sh" "$version" "$work/HealthCheck-$version.dmg"
(cd "$work" && /usr/bin/shasum -a 256 "HealthCheck-$version.dmg" > SHA256SUMS)
mv "$work" "$dest"
cat <<MSG
Versão pronta em $dest
Para publicar, com a versão já na main:
  gh release create v$version --target main --title "HealthCheck $version" --notes-file "$dest/NOTAS.md" \\
    "$dest/HealthCheck-$version.dmg" "$dest/appcast.xml" "$dest/SHA256SUMS"
MSG
