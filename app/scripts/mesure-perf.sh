#!/bin/bash
# Mesure de performance d'un theme (protocole de la spec §5.7).
# Usage, depuis le dossier app/ : scripts/mesure-perf.sh <theme> [binaire]
# Lance le binaire (par defaut .build/release/MonitorMac, relatif a app/)
# avec -theme <theme> et -journalAffichage YES, le met au premier plan,
# attend 60 s, releve CPU/RSS/heap, attend 300 s, releve a nouveau, tue le
# processus et imprime une ligne :
#   <theme> CPU x.x %  RSS a->b Mo  registres n1->n2  empreinte f1->f2
#
# La mesure est refusee (code de sortie non nul, message explicite) quand
# elle ne vaut rien : processus mort, heap muet ou sans la ligne des
# registres, ou affichage suspendu (fenetre cachee ou recouverte : l'app
# cesse alors de redessiner et son CPU baisse d'elle-meme) a un moment
# quelconque apres les 60 s de mise en route, ou jamais devenu actif.
set -euo pipefail

usage="usage (depuis app/) : scripts/mesure-perf.sh <theme> [binaire]"
theme="${1:?$usage}"
binaire="${2:-.build/release/MonitorMac}"

refuser() {
  echo "mesure-perf : $theme — mesure refusée : $1" >&2
  exit 1
}

trap 'echo "mesure-perf : échec inattendu ligne $LINENO" >&2' ERR

[ -x "$binaire" ] || refuser "binaire introuvable : $binaire ($usage)"

# "MM:SS.ss" ou "HH:MM:SS.ss" -> secondes
secondes() {
  echo "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'
}

vivant() {
  kill -0 "$pid" 2>/dev/null || refuser "le processus $pid s'est arrêté avant le relevé ($1)"
}

# Releve heap une fois ; refuse si heap ne repond pas ou si la ligne des
# dictionnaires de registres d'observation manque (registres --).
releve_heap() {
  local sortie
  if ! sortie=$(heap "$pid" 2>/dev/null) || [ -z "$sortie" ]; then
    refuser "heap ne répond pas pour le PID $pid (registres --)"
  fi
  registres=$(awk '/ObservationRegistrar\.\(State/ && /DictionaryStorage/ { print $1; exit }' <<<"$sortie")
  [ -n "$registres" ] || refuser "ligne des registres d'observation absente de heap (registres --)"
  empreinte=$(awk -F'Physical footprint:' '/Physical footprint:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }' <<<"$sortie")
  [ -n "$empreinte" ] || empreinte="--"
}

rss_mo() {
  ps -o rss= -p "$pid" | awk '{ printf "%.0f", $1 / 1024 }'
}

cpu_s() {
  secondes "$(ps -o time= -p "$pid" | tr -d ' ')"
}

# Lignes « affichage: … » ecrites par l'app ; etat a la ligne n.
journal=$(mktemp -t mesure-perf)
etat_a() {
  grep '^affichage: ' "$journal" | head -n "$1" | tail -n 1 | sed 's/^affichage: //'
}

"$binaire" -theme "$theme" -journalAffichage YES >/dev/null 2>"$journal" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; rm -f "$journal"' EXIT

# Au premier plan : recouverte, la fenetre suspend son affichage.
sleep 3
vivant "mise au premier plan"
if ! osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true" >/dev/null 2>&1; then
  echo "mesure-perf : avertissement — impossible de mettre l'app au premier plan (autorisation System Events ?) ; gardez sa fenêtre visible." >&2
fi

sleep 57
vivant "60 s"
grep -q '^affichage: actif$' "$journal" || refuser "l'affichage n'est jamais devenu actif (fenêtre jamais visible ?)"
lignes60=$(grep -c '^affichage: ' "$journal" || true)
[ "$(etat_a "$lignes60")" = "actif" ] || refuser "affichage suspendu à 60 s (fenêtre cachée ou recouverte)"
cpu1=$(cpu_s)
rss1=$(rss_mo)
releve_heap
reg1=$registres
emp1=$empreinte

sleep 300
vivant "360 s"
cpu2=$(cpu_s)
rss2=$(rss_mo)
releve_heap
reg2=$registres
emp2=$empreinte

kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

if tail -n +"$((lignes60 + 1))" <(grep '^affichage: ' "$journal") | grep -q 'suspendu'; then
  refuser "affichage suspendu pendant la mesure (fenêtre cachée ou recouverte)"
fi

cpu=$(awk -v a="$cpu1" -v b="$cpu2" 'BEGIN { printf "%.1f", (b - a) * 100 / 300 }')
echo "$theme CPU $cpu %  RSS $rss1->$rss2 Mo  registres $reg1->$reg2  empreinte $emp1->$emp2"
