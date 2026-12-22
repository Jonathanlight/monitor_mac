#!/bin/bash
# Mesure de performance d'un theme (protocole de la spec §5.7).
# Usage : mesure-perf.sh <theme> [binaire]
# Lance le binaire avec -theme <theme>, attend 60 s, releve CPU/RSS/heap,
# attend 300 s, releve a nouveau, tue le processus et imprime une ligne :
#   <theme> CPU x.x %  RSS a->b Mo  registres n1->n2  empreinte f1->f2
set -euo pipefail

theme="${1:?usage: mesure-perf.sh <theme> [binaire]}"
binaire="${2:-.build/release/MonitorMac}"

# "MM:SS.ss" ou "HH:MM:SS.ss" -> secondes
secondes() {
  echo "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'
}

# premiere colonne de la ligne des dictionnaires de registres d'observation
registres() {
  { heap "$1" 2>/dev/null || true; } | awk '/ObservationRegistrar\.\(State/ && /DictionaryStorage/ { if (!found) print $1; found = 1 } END { if (!found) print 0 }'
}

empreinte() {
  { heap "$1" 2>/dev/null || true; } | awk -F'Physical footprint:' '/Physical footprint:/ { if (!n++) { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2 } }'
}

rss_mo() {
  ps -o rss= -p "$1" | awk '{ printf "%.0f", $1 / 1024 }'
}

"$binaire" -theme "$theme" >/dev/null 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

sleep 60
cpu1=$(secondes "$(ps -o time= -p "$pid" | tr -d ' ')")
rss1=$(rss_mo "$pid")
reg1=$(registres "$pid")
emp1=$(empreinte "$pid")

sleep 300
cpu2=$(secondes "$(ps -o time= -p "$pid" | tr -d ' ')")
rss2=$(rss_mo "$pid")
reg2=$(registres "$pid")
emp2=$(empreinte "$pid")

kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

cpu=$(awk -v a="$cpu1" -v b="$cpu2" 'BEGIN { printf "%.1f", (b - a) * 100 / 300 }')
echo "$theme CPU $cpu %  RSS $rss1->$rss2 Mo  registres $reg1->$reg2  empreinte $emp1->$emp2"
