#!/usr/bin/env bash
# Muestra EN VIVO qué versión de Developer Hub responde, hasta pulsar Ctrl+C.
# Hace peticiones sin parar y redibuja la pantalla con el reparto de las últimas peticiones
# (ventana deslizante) y una línea de bloques de colores: cada bloque es una petición.
# La versión sale del <title> de la página, que viene de APP_VERSION en el Rollout.
#
# Uso:  bash scripts/trafico-vivo.sh [nombre=url ...]
#       bash scripts/trafico-vivo.sh active=http://10.5.0.3:30800 preview=http://10.5.0.3:30801
#       VENTANA=100 bash scripts/trafico-vivo.sh
set -uo pipefail

[ $# -eq 0 ] && set -- active=http://10.5.0.3:30800 preview=http://10.5.0.3:30801
VENTANA="${VENTANA:-50}"   # peticiones que se cuentan para el porcentaje

nombres=(); urls=(); historial=()
for arg in "$@"; do
  case "$arg" in
    *=*) nombres+=("${arg%%=*}"); urls+=("${arg#*=}") ;;
    *)   nombres+=("$arg");       urls+=("$arg") ;;
  esac
  historial+=("")
done

color() {   # color ANSI por versión
  case "$1" in
    v1) printf '\033[34m' ;;   # azul
    v2) printf '\033[32m' ;;   # verde
    v3) printf '\033[33m' ;;   # amarillo
    *)  printf '\033[31m' ;;   # rojo: error u otra
  esac
}
NORMAL=$'\033[0m'

dibujar() {
  tput cup 0 0
  printf 'Tráfico en vivo · %s · últimas %s peticiones por URL · Ctrl+C para salir\033[K\n\033[K\n' "$(date +%H:%M:%S)" "$VENTANA"
  for i in "${!urls[@]}"; do
    # shellcheck disable=SC2086
    set -- ${historial[$i]}
    total=$#
    printf '\033[1m%s\033[0m  %s\033[K\n' "${nombres[$i]}" "${urls[$i]}"
    printf '%s\n' "$@" | sort | uniq -c | while read -r n version; do
      [ "$total" -eq 0 ] && break
      porcentaje=$(( n * 100 / total ))
      barra="$(printf '%*s' $(( porcentaje / 2 )) '' | tr ' ' '#')"
      printf '  %s%-6s %3d %%  %s%s\033[K\n' "$(color "$version")" "$version" "$porcentaje" "$barra" "$NORMAL"
    done
    printf '  '
    for version in "$@"; do printf '%s█' "$(color "$version")"; done
    printf '%s\033[K\n\033[K\n' "$NORMAL"
  done
  tput ed
}

trap 'tput cnorm; printf "%s\n" "$NORMAL"; exit 0' INT TERM
tput civis
clear
peticiones=0
while true; do
  for i in "${!urls[@]}"; do
    version="$(curl -s --max-time 3 "${urls[$i]}/" | sed -n 's#.*<title>Developer Hub · \([^<]*\)</title>.*#\1#p')"
    # Añade la petición y se queda solo con las últimas $VENTANA
    historial[$i]="$(echo ${historial[$i]} "${version:-error}" | awk -v n="$VENTANA" '{s = NF > n ? NF - n + 1 : 1; for (j = s; j <= NF; j++) printf "%s ", $j}')"
  done
  peticiones=$(( peticiones + 1 ))
  (( peticiones % 3 == 0 )) && dibujar
  sleep 0.05
done
