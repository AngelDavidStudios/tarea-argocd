#!/usr/bin/env bash
# Mide qué versión de Developer Hub responde en un Service del Blue-Green.
# Active (30800) = lo que ven los usuarios; preview (30801) = la versión verde antes de promover.
# La versión sale del <title> de la página, que viene de APP_VERSION en el Rollout.
#
# Uso:  bash scripts/trafico.sh [peticiones] [url]
#       bash scripts/trafico.sh 50 http://10.5.0.3:30801
set -uo pipefail

PETICIONES="${1:-50}"
URL="${2:-http://10.5.0.3:30800}"

versiones="$(for _ in $(seq 1 "$PETICIONES"); do
  version="$(curl -s --max-time 5 "$URL/" | sed -n 's#.*<title>Developer Hub · \([^<]*\)</title>.*#\1#p')"
  echo "${version:-error}"
done)"

echo "Peticiones: $PETICIONES → $URL"
echo "$versiones" | sort | uniq -c | while read -r n version; do
  porcentaje=$(( n * 100 / PETICIONES ))
  barra="$(printf '%*s' $(( porcentaje / 2 )) '' | tr ' ' '#')"
  printf '%-6s %4d  %3d %%  %s\n' "$version" "$n" "$porcentaje" "$barra"
done
