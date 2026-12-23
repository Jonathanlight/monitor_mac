#!/bin/bash
# Mesure de performance d'un theme (protocole de la spec §5.7).
# Usage, depuis le dossier app/ : scripts/mesure-perf.sh <theme> [binaire]
# Lance le binaire (par defaut .build/release/MonitorMac, relatif a app/)
# avec -theme <theme> et -journalAffichage YES, le met au premier plan,
# attend 60 s, releve CPU/RSS/heap, attend 300 s, releve a nouveau, tue le
# processus et imprime une ligne :
#   <theme> CPU x.x %  RSS a->b Mo  registres n1->n2  empreinte f1->f2
#
# Mode Explorateur : scripts/mesure-perf.sh --explorateur <theme> [binaire]
# Lance le binaire avec -theme <theme> -onglet explorateur
# -analyseAuLancement YES -journalAffichage YES, attend la ligne
# `analyse: terminee` (45 min au plus) et imprime :
#   <theme> explorateur CPU total x.xx s  durée y s
# La mesure porte sur ce que coute l'onglet affiche pendant l'analyse (spec
# etape 2 §4.6) : fenetre cachee, macOS ne fait plus rien dessiner et l'app
# arrete ses animations, le chiffre ne dirait plus rien du theme. La fenetre
# peut s'ouvrir derriere le terminal (une boucle la ramene au premier plan) ;
# une fois apparue, une seule disparition refuse la mesure. Refusee aussi si
# l'analyse ne termine pas.
#
# La mesure est refusee (code de sortie non nul, message explicite) quand
# elle ne vaut rien : processus mort, heap muet ou sans la ligne des
# registres, ou affichage suspendu (fenetre cachee ou recouverte : l'app
# cesse alors de redessiner et son CPU baisse d'elle-meme) a un moment
# quelconque apres les 60 s de mise en route, ou jamais devenu actif.
set -euo pipefail

usage="usage (depuis app/) : scripts/mesure-perf.sh [--explorateur] <theme> [binaire]"
explorateur=0
if [ "${1:-}" = "--explorateur" ]; then
  explorateur=1
  shift
fi
theme="${1:?$usage}"
binaire="${2:-.build/release/MonitorMac}"

refuser() {
  echo "mesure-perf : $theme — mesure refusée : $1" >&2
  echo "" >&2
  echo "--- diagnostic : lignes fenetre: du journal ---" >&2
  grep '^fenetre: ' "$journal" 2>/dev/null | cat -n >&2 || echo "  (aucune ligne fenetre: dans le journal)" >&2
  echo "--- diagnostic : lignes analyse: du journal ---" >&2
  grep '^analyse: ' "$journal" 2>/dev/null | cat -n >&2 || echo "  (aucune ligne analyse: dans le journal)" >&2
  echo "--- diagnostic : lignes affichage: du journal ---" >&2
  grep '^affichage: ' "$journal" 2>/dev/null | cat -n >&2 || echo "  (aucune ligne affichage: dans le journal)" >&2
  echo "--- diagnostic : dernières 20 lignes du journal ---" >&2
  tail -n 20 "$journal" 2>/dev/null | cat -n >&2 || echo "  (journal vide ou inaccessible)" >&2
  echo "--- fin diagnostic ---" >&2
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

# Mettre le processus au premier plan via System Events.
mettre_au_premier_plan() {
  if osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true" >/dev/null 2>&1; then
    echo "mesure-perf : info — osascript frontmost réussi pour PID $pid" >&2
  else
    echo "mesure-perf : avertissement — impossible de mettre l'app au premier plan (autorisation System Events ?) ; gardez sa fenêtre visible." >&2
  fi
}

# Empêcher la mise en veille de l'écran pendant la mesure (l'analyse
# explorateur peut durer 20 min sans interaction).
caffeinate -d -w $$ &
caf_pid=$!

# Fichier de log pour les messages info du mode explorateur.
# Toute sortie sur stderr pendant l'analyse risque de faire remonter la
# fenêtre du terminal (Warp, iTerm…) et de recouvrir l'app.
script_log=$(mktemp -t mesure-perf-log)

if [ "$explorateur" = 1 ]; then
  "$binaire" -theme "$theme" -onglet explorateur -analyseAuLancement YES \
    -journalAffichage YES >/dev/null 2>"$journal" &
else
  "$binaire" -theme "$theme" -journalAffichage YES >/dev/null 2>"$journal" &
fi
pid=$!
front_pid=0
trap 'kill "$pid" 2>/dev/null || true; kill "$caf_pid" 2>/dev/null || true; [ "$front_pid" -gt 0 ] && kill "$front_pid" 2>/dev/null; rm -f "$journal" "$script_log"' EXIT

if [ "$explorateur" = 1 ]; then
  # `-analyseAuLancement` demarre l'analyse a l'ouverture, avant qu'on
  # puisse mettre la fenetre au premier plan : une boucle la remonte toutes
  # les 2 s jusqu'a ce qu'elle soit visible, puis s'arrete (elle ne dispute
  # pas le premier plan a l'utilisateur pendant l'analyse).
  (
    sleep 1
    while kill -0 "$pid" 2>/dev/null; do
      osascript <<SCPT >/dev/null 2>&1 || true
tell application "System Events"
  tell (first process whose unix id is $pid)
    set frontmost to true
    try
      perform action "AXRaise" of window 1
    end try
  end tell
end tell
SCPT
      sleep 2
    done
  ) &
  front_pid=$!

  derniere_fenetre() { grep '^fenetre: ' "$journal" | tail -n 1 | sed 's/^fenetre: //'; }
  # Lignes `fenetre:` du lancement, tolerees ; apres elles, une seule
  # `fenetre: cachee` refuse la mesure, meme si la fenetre revient ensuite.
  # Sans tube : avec pipefail, `grep -q` qui sort tot ferait echouer le tube.
  lignes_avant_mesure=0
  fenetre_cachee_pendant_analyse() {
    awk -v n="$lignes_avant_mesure" '/^fenetre: / { k++; if (k > n && $0 == "fenetre: cachee") t = 1 } END { exit !t }' "$journal"
  }
  attendre_ligne() { # motif, delai max en s, [1 : refuser des que la fenetre est cachee]
    local i
    for ((i = 0; i < $2 * 2; i++)); do
      if [ "${3:-0}" = 1 ] && fenetre_cachee_pendant_analyse; then
        refuser "fenêtre cachée ou recouverte pendant l'analyse (après $((SECONDS - debut)) s)"
      fi
      grep -q "^$1\$" "$journal" && return 0
      kill -0 "$pid" 2>/dev/null || refuser "le processus $pid s'est arrêté pendant l'analyse"
      sleep 0.5
    done
    return 1
  }

  attendre_ligne 'analyse: demarree' 30 || refuser "l'analyse ne s'est pas lancée (argument non lu ?)"
  # Toute l'analyse est comptee, y compris le lancement.
  cpu_debut=$(cpu_s)
  debut=$SECONDS

  # La premiere ligne `fenetre: visible` est l'etat de depart de l'app, pas
  # une observation : la fenetre est tenue pour apparue quand le dernier
  # etat est `visible` deux secondes de suite (60 s au plus).
  stable=0
  for ((i = 0; i < 120 && stable < 4; i++)); do
    if [ "$(derniere_fenetre)" = "visible" ]; then stable=$((stable + 1)); else stable=0; fi
    vivant "apparition de la fenêtre"
    sleep 0.5
  done
  [ "$stable" -ge 4 ] || refuser "fenêtre jamais visible en 60 s (dernier état : '$(derniere_fenetre)')"
  lignes_avant_mesure=$(grep -c '^fenetre: ' "$journal" || true)
  kill "$front_pid" 2>/dev/null || true
  front_pid=0

  attendre_ligne 'analyse: terminee' 2700 1 || refuser "l'analyse n'a pas terminé en 45 min"
  cpu_fin=$(cpu_s)
  duree=$((SECONDS - debut))
  # Une ligne ecrite entre les deux lectures du dernier tour.
  fenetre_cachee_pendant_analyse && refuser "fenêtre cachée ou recouverte pendant l'analyse (au relevé final)"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  cpu=$(awk -v a="$cpu_debut" -v b="$cpu_fin" 'BEGIN { printf "%.2f", b - a }')
  echo "$theme explorateur CPU total $cpu s  durée $duree s"
  exit 0
fi

# Mode normal : au premier plan après la mise en route.
sleep 3
vivant "mise au premier plan"
mettre_au_premier_plan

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

if tail -n +$((lignes60 + 1)) <(grep '^affichage: ' "$journal") | grep -q 'suspendu'; then
  refuser "affichage suspendu pendant la mesure (fenêtre cachée ou recouverte)"
fi

cpu=$(awk -v a="$cpu1" -v b="$cpu2" 'BEGIN { printf "%.1f", (b - a) * 100 / 300 }')
echo "$theme CPU $cpu %  RSS $rss1->$rss2 Mo  registres $reg1->$reg2  empreinte $emp1->$emp2"
