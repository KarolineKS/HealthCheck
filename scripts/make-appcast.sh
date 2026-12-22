#!/bin/bash
# Writes the signed appcast.xml next to the DMG: it is what installed copies read to find out there is a new version.
# The notes come from the version's section in CHANGELOG.md. The signing key stays in the maintainer's Keychain.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-}" dmg="${2:-}"
if (( $# != 2 )) || ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -f "$dmg" && "$(basename "$dmg")" == "HealthCheck-$version.dmg" ]]; then
  echo 'Uso: scripts/make-appcast.sh X.Y.Z caminho/HealthCheck-X.Y.Z.dmg' >&2; exit 2
fi
out="$(cd "$(dirname "$dmg")" && pwd)/appcast.xml"
[[ ! -e "$out" ]] || { echo "Já existe: $out" >&2; exit 1; }
tool="$(find "$root/dist/.swift-build-arm64/artifacts" "$root/.build/artifacts" -path '*/bin/generate_appcast' -type f 2>/dev/null | head -1)"
[[ -n "$tool" ]] || { echo 'Falta o Sparkle. Rode swift package resolve.' >&2; exit 1; }
prefix="${HEALTHCHECK_DOWNLOAD_PREFIX:-https://github.com/KarolineKS/HealthCheck/releases/download/v$version/}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$dmg" "$work/"
/usr/bin/awk -v version="$version" '/^## /{inside = index($0, "## [" version "]") == 1; next} inside' "$root/CHANGELOG.md" > "$work/HealthCheck-$version.md"
grep -q '[^[:space:]]' "$work/HealthCheck-$version.md" || { echo "O CHANGELOG.md não fala da versão $version." >&2; exit 1; }
"$tool" --account healthcheck --embed-release-notes --download-url-prefix "$prefix" "$work"
grep -q 'sparkle:edSignature' "$work/appcast.xml" || { echo 'O appcast saiu sem assinatura.' >&2; exit 1; }
cp "$work/HealthCheck-$version.md" "$(dirname "$out")/NOTAS.md"
mv "$work/appcast.xml" "$out"
printf 'Appcast: %s\n' "$out"
