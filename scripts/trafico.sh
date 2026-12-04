#!/usr/bin/env bash
# Mide qué versión de Developer Hub atiende a los usuarios durante el canary.
# Cada petición abre una conexión nueva contra el NodePort, así que el Service la reparte entre
# los Pods estables y los canary en proporción al número de Pods (el peso del Rollout).
# La versión sale del <title> de la página, que viene de APP_VERSION en el Rollout.
#
# Uso:  bash scripts/trafico.sh [peticiones] [url]
#       bash scripts/trafico.sh 100 http://10.5.0.3:30700
set -uo pipefail

PETICIONES="${1:-100}"
URL="${2:-http://10.5.0.3:30700}"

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
