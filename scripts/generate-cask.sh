#!/bin/bash
set -euo pipefail
if (( $# != 4 )); then
  echo 'Uso: scripts/generate-cask.sh X.Y.Z caminho/HealthCheck-X.Y.Z.dmg URL_HTTPS_DO_DMG URL_HTTPS_DO_PROJETO' >&2
  exit 2
fi
version="$1" dmg="$2" url="$3" homepage="$4"
https_pattern='^https://[A-Za-z0-9][A-Za-z0-9._:/~?%&=+@-]*$'
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$(basename "$dmg")" == "HealthCheck-$version.dmg" && -f "$dmg" && "$url" =~ $https_pattern && "$homepage" =~ $https_pattern ]]; then
  echo 'Informe a versão, seu DMG final e dois URLs HTTPS reais (sem fragmentos ou aspas).' >&2; exit 2
fi
sha="$(/usr/bin/shasum -a 256 <"$dmg" | /usr/bin/awk '{print $1}')"
cat <<EOF
cask "healthcheck" do
  version "$version"
  sha256 "$sha"

  url "$url"
  name "HealthCheck"
  desc "Local macOS dashboard for system resources, processes, ports, and Docker"
  homepage "$homepage"

  auto_updates true
  depends_on macos: :sonoma
  depends_on arch: :arm64

  app "HealthCheck.app"
end
EOF
