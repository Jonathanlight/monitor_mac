#!/bin/bash
#
# Tests unitaires des fonctions de monitor_mac.sh
#
# Usage : ./tests/run_tests.sh
#
# Le script est source en mode bibliotheque : ses fonctions sont definies mais
# son point d'entree ne s'execute pas.

MONITOR_MAC_LIB=1 . "$(dirname "$0")/../monitor_mac.sh"

# analyze() lit les variables de couleur (C_BGRN et consorts) pour composer
# VERDICT_COLOR. En mode bibliotheque, setup_colors n'est jamais appelee par
# le point d'entree normal : sans cet appel, set -u ferait echouer le premier
# test qui invoque analyze() sur une variable non liee.
setup_colors

T_OK=0
T_KO=0

assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        printf '  OK  %s\n' "$label"
        T_OK=$(( T_OK + 1 ))
    else
        printf '  KO  %s\n      attendu : [%s]\n      obtenu  : [%s]\n' \
            "$label" "$expected" "$actual"
        T_KO=$(( T_KO + 1 ))
    fi
}

printf '\nEchappement JSON\n'

assert_eq "texte simple" \
    'Spotify' "$(json_escape 'Spotify')"

assert_eq "guillemet double" \
    'Say \"hi\"' "$(json_escape 'Say "hi"')"

assert_eq "antislash" \
    'C:\\chemin' "$(json_escape 'C:\chemin')"

assert_eq "antislash puis guillemet" \
    'a\\b\"c' "$(json_escape 'a\b"c')"

assert_eq "accents preserves" \
    'café' "$(json_escape 'café')"

assert_eq "chaine vide" \
    '' "$(json_escape '')"

assert_eq "tabulation" \
    'a\tb' "$(json_escape "$(printf 'a\tb')")"

assert_eq "caractere ESC (0x1B)" \
    'a\u001bb' "$(json_escape "$(printf 'a\033b')")"

assert_eq "octet 0x1F" \
    'a\u001fb' "$(json_escape "$(printf 'a\x1fb')")"

assert_eq "saut de ligne reel" \
    'line1\nline2' "$(json_escape "$(printf 'line1\nline2')")"

assert_eq "backspace et form feed" \
    'a\bb\fc' "$(json_escape "$(printf 'a\bb\fc')")"

assert_eq "sans argument" \
    '' "$(json_escape)"

printf '\nDiagnostics structures\n'

DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

diag_add "throttle" 3 "Le CPU est bride."
diag_add "swap" 2 "Swap actif."

assert_eq "nombre de codes"    "2"        "${#DIAG_CODES[@]}"
assert_eq "nombre de severites" "2"       "${#DIAG_SEVS[@]}"
assert_eq "nombre de messages"  "2"       "${#DIAG_MSGS[@]}"
assert_eq "premier code"       "throttle" "${DIAG_CODES[0]}"
assert_eq "seconde severite"   "2"        "${DIAG_SEVS[1]}"
assert_eq "second message"     "Swap actif." "${DIAG_MSGS[1]}"
assert_eq "texte d affichage"  "Le CPU est bride.\nSwap actif.\n" "$DIAG_LINES"

printf '\nJSON : blocs scalaires\n'

# emit_json lira PROC_FILE et les tableaux de diagnostics une fois la tache 5
# implementee. Les initialiser des maintenant, a vide : sans cela, ce bloc de
# test casserait retroactivement en fin de plan, alors qu'il passait au moment
# ou il a ete ecrit.
PROC_FILE=$(mktemp -t monitor_mac_test); : > "$PROC_FILE"
DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

NCPU=16; MEM_TOTAL_MB=32768; OSVER="26.6"; ARCH="x86_64"
CPU_BUSY=46.1; CPU_USER=9.82; CPU_SYS=37.8; CPU_IDLE=53.9
LOAD1=3.2; LOAD5=11.0; LOAD15=23.5; LOAD_PCT=20
MEM_USED_MB=22528; MEM_WIRED_MB=3379; MEM_COMP_MB=1434; MEM_PCT=68
SWAP_USED_MB=476; SWAP_TOTAL_MB=2048

JSON_OUT=$(emit_json)

assert_eq "json valide" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "version du schema" "1" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"

assert_eq "nombre de coeurs" "16" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["host"]["ncpu"])')"

assert_eq "cpu systeme" "37.8" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["cpu"]["sys"])')"

assert_eq "charge 15 min" "23.5" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["load"]["m15"])')"

assert_eq "memoire utilisee" "22528" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["mem"]["used_mb"])')"

[ -n "${PROC_FILE:-}" ] && rm -f "$PROC_FILE"

printf '\nJSON : bridage, capteurs, verdict\n'

SPEED_LIMIT=20; THERM_LEVEL="critique"; THROTTLE_CAUSE="alimentation"
POWER_SOURCE="batterie"; BATT_PCT=26
BATT_CONDITION="Service Recommended"; BATT_CYCLES=1577
TEMP_C=""; FAN_RPM=""; POWER_W=""
VERDICT="SURCHARGE"; VERDICT_LEVEL=3

JSON_OUT=$(emit_json)

assert_eq "json toujours valide" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "cause du bridage" "alimentation" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["cause"])')"

assert_eq "condition batterie" "Service Recommended" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["condition"])')"

assert_eq "cycles batterie" "1577" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["cycles"])')"

assert_eq "capteurs indisponibles" "False" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["available"])')"

assert_eq "temperature nulle et non zero" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["temp_c"])')"

assert_eq "niveau du verdict" "3" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"

TEMP_C=68.32; FAN_RPM=5619; POWER_W=4.41
JSON_OUT=$(emit_json)

assert_eq "capteurs disponibles" "True" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["available"])')"

assert_eq "temperature mesuree" "68.32" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["temp_c"])')"

printf '\nJSON : champs scalaires vides -> null\n'

# Aucune fonction collect_* ne laisse aujourd'hui un scalaire vide, mais rien
# dans emit_json ne s'en protege localement. Ce test force le cas pour
# verifier que le document reste decodable et que le champ absent se
# distingue d'un champ a zero.
CPU_BUSY=""
JSON_OUT=$(emit_json)

assert_eq "json valide meme avec un scalaire vide" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "scalaire vide emis en null" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["cpu"]["busy"])')"

CPU_BUSY=46.1

printf '\nJSON : swap total nul\n'

SWAP_TOTAL_MB=0
JSON_OUT=$(emit_json)

assert_eq "json valide avec swap total nul" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "pourcentage swap a zero, pas null" "0" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["swap"]["pct"])')"

SWAP_TOTAL_MB=2048

printf '\nJSON : verdict.level derive de severity, pas du libelle\n'

# VERDICT_LEVEL vient desormais de la meme source que VERDICT (severity, dans
# analyze()), pas d'une relecture du libelle. Ce test appelle analyze() pour
# de vrai, sur les quatre paliers, et verifie que level et label restent en
# phase : c'est le seul test qui protegerait contre un retour de cette classe
# de bug (deriver un niveau numerique en relisant une chaine d'affichage).
GUILTY_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$GUILTY_PROC_FILE"
PROC_FILE="$GUILTY_PROC_FILE"

# Base saine : rien ne doit declencher de diagnostic. Chaque palier ne
# modifie qu'une seule dimension par rapport a cette base.
NCPU=8; LOAD1=1.0; LOAD5=1.0; LOAD15=1.0; LOAD_PCT=10
CPU_USER=10; CPU_SYS=5
SPEED_LIMIT=100; THERM_LEVEL="normal"; THROTTLE_CAUSE="inconnue"; POWER_SOURCE="secteur"
SWAP_USED_MB=0; SWAP_TOTAL_MB=2048
MEM_PCT=50

analyze
JSON_OUT=$(emit_json)
assert_eq "niveau 0 (SAIN) : level" "0" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"
assert_eq "niveau 0 (SAIN) : label" "SAIN" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["label"])')"

MEM_PCT=85    # seule dimension modifiee : memoire entre 80 et 89%
analyze
JSON_OUT=$(emit_json)
assert_eq "niveau 1 (CORRECT) : level" "1" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"
assert_eq "niveau 1 (CORRECT) : label" "CORRECT" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["label"])')"

MEM_PCT=50; SWAP_USED_MB=200    # seule dimension modifiee : pression de swap
analyze
JSON_OUT=$(emit_json)
assert_eq "niveau 2 (TENDU) : level" "2" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"
assert_eq "niveau 2 (TENDU) : label" "TENDU" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["label"])')"

SWAP_USED_MB=0; MEM_PCT=95    # seule dimension modifiee : memoire critique
analyze
JSON_OUT=$(emit_json)
assert_eq "niveau 3 (SURCHARGE) : level" "3" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"
assert_eq "niveau 3 (SURCHARGE) : label" "SURCHARGE" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["label"])')"

MEM_PCT=50
rm -f "$GUILTY_PROC_FILE"

printf '\n%d tests reussis, %d echecs\n\n' "$T_OK" "$T_KO"
[ "$T_KO" -eq 0 ]
