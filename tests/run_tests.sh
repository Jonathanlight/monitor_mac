#!/bin/bash
#
# Tests unitaires des fonctions de monitor_mac.sh
#
# Usage : ./tests/run_tests.sh
#
# Le script est source en mode bibliotheque : ses fonctions sont definies mais
# son point d'entree ne s'execute pas.

MONITOR_MAC_LIB=1 . "$(dirname "$0")/../monitor_mac.sh"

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

[ -n "${PROC_FILE:-}" ] && rm -f "$PROC_FILE"

printf '\n%d tests reussis, %d echecs\n\n' "$T_OK" "$T_KO"
[ "$T_KO" -eq 0 ]
