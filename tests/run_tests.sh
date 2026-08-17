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

# Vide plutot que supprime : emit_json lit desormais PROC_FILE (tache 5) pour
# construire "procs". Le supprimer laisserait la variable pointer sur un
# fichier disparu et emit_json echouerait a l'ouvrir dans les blocs de test
# suivants, qui ne portent pourtant pas sur les processus.
[ -n "${PROC_FILE:-}" ] && : > "$PROC_FILE"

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

# collect_battery_health() laisse BATT_CYCLES a sa valeur d'initialisation
# quand system_profiler echoue (return anticipe avant toute affectation).
# Cette valeur d'initialisation doit etre vide, pas "0" : "0 cycle" est une
# mesure, une lecture impossible est une absence de mesure. Comme
# json_num_or_null, sensors.available et battery.pct traitent deja cette
# distinction, throttle.battery.cycles doit la traiter de la meme facon.
BATT_CYCLES=""
JSON_OUT=$(emit_json)

assert_eq "lecture batterie echouee : cycles = null, pas 0" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["cycles"])')"

BATT_CYCLES=1577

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
rm -f "$PROC_FILE"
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

# run_selftest() appelle desormais analyze() avant de valider son document
# JSON (correction de la ronde 1) : sans cet appel, "diagnostics" resterait
# un tableau vide et "verdict" resterait au niveau par defaut, quel que soit
# l'etat reel de la machine. Ce test reproduit le meme enchainement
# (analyze() puis emit_json()) sur un scenario qui garantit un diagnostic,
# pour couvrir cette regression precisement.
assert_eq "niveau 3 (SURCHARGE) : diagnostics non vide" "True" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["diagnostics"]) > 0)')"

MEM_PCT=50
rm -f "$GUILTY_PROC_FILE"

printf '\nJSON : processus et diagnostics\n'

PROC_FILE=$(mktemp -t monitor_mac_test)
printf '67.4\t235\t40.0\t758\t40.0\tWindowServer\n'   >  "$PROC_FILE"
printf '12.0\t999\t5.0\t100\t5.0\tdit "bonjour"\n'    >> "$PROC_FILE"

DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
diag_add "throttle" 3 "Le CPU est bride."

JSON_OUT=$(emit_json)

assert_eq "json valide malgre un guillemet" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "nombre de processus" "2" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["procs"]))')"

assert_eq "nom avec guillemets" 'dit "bonjour"' \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][1]["name"])')"

assert_eq "processus protege" "True" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][0]["protected"])')"

assert_eq "processus non protege" "False" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][1]["protected"])')"

assert_eq "code du diagnostic" "throttle" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["diagnostics"][0]["code"])')"

assert_eq "severite du diagnostic" "3" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["diagnostics"][0]["severity"])')"

# Le champ numerique d un processus passe par json_num_or_null au meme titre
# que les autres blocs du document : verifie ici sur "score", "cpu", "mem_mb"
# et "power" pour le premier processus.
assert_eq "cpu du processus decode en nombre" "40.0" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][0]["cpu"])')"

assert_eq "score du processus decode en nombre" "67.4" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][0]["score"])')"

printf '\nJSON : nom de processus contenant un guillemet, verification stricte\n'

# Le test le plus important du plan : un nom de processus non maitrise
# (issu de top/ps) casserait tout le document JSON sans echappement. On ne se
# contente pas de constater que le JSON est valide : on decode le document et
# on compare la chaine obtenue a l originale, caractere pour caractere.
assert_eq "nom du processus restitue a l identique apres decodage" \
    'dit "bonjour"' \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["procs"][1]["name"] == "dit \"bonjour\"", "mismatch"; print(d["procs"][1]["name"])')"

rm -f "$PROC_FILE"

printf '\nJSON : diagnostic multi-lignes, DIAG_MSGS stocke un antislash-n litteral\n'

# DIAG_MSGS stocke "\n" comme deux caracteres litteraux (antislash puis n),
# destines a "printf '%b'" pour l affichage terminal (DIAG_LINES). Sans
# conversion prealable, json_escape echapperait cet antislash et produirait
# la sequence JSON "\\n" : le decodeur rendrait alors un antislash suivi de
# la lettre n, pas un saut de ligne. C est le seul test qui protege de ce
# defaut, illustre ici avec un message construit exactement comme
# "sys_dominant" (deux lignes separees par un antislash-n litteral).
EMPTY_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$EMPTY_PROC_FILE"
PROC_FILE="$EMPTY_PROC_FILE"

DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
diag_add "sys_dominant" 2 "Premiere ligne du diagnostic.\n  Seconde ligne, indentee."

JSON_OUT=$(emit_json)

assert_eq "diagnostic multi-lignes : vrai saut de ligne, pas un antislash suivi de n" \
    "$(printf 'Premiere ligne du diagnostic.\n  Seconde ligne, indentee.')" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["diagnostics"][0]["message"])')"

rm -f "$EMPTY_PROC_FILE"

printf '\nJSON : json_num_or_null durci contre les valeurs non numeriques\n'

assert_eq "chaine non numerique -> null" \
    "null" "$(json_num_or_null 'procD')"

assert_eq "entier -> emis tel quel" \
    "42" "$(json_num_or_null '42')"

assert_eq "decimal -> emis tel quel" \
    "3.14" "$(json_num_or_null '3.14')"

assert_eq "negatif -> emis tel quel" \
    "-5" "$(json_num_or_null '-5')"

assert_eq "decimal negatif -> emis tel quel" \
    "-2.5" "$(json_num_or_null '-2.5')"

assert_eq "chaine vide -> null (comportement inchange)" \
    "null" "$(json_num_or_null '')"

printf '\nJSON : desalignement de colonnes sur un champ vide non terminal\n'

# Reproduction exacte du defaut signale en revue : IFS=<tab> fusionne les
# tabulations consecutives comme des blancs, donc un champ vide avant le
# dernier ("score" ici) decale toutes les colonnes suivantes d'une position.
# "pow" recoit alors le nom du processus ("procD") au lieu d'un nombre. Sans
# le durcissement de json_num_or_null, ce texte brut serait emis tel quel
# dans le champ "power" et casserait le document (chaine non quotee dans un
# contexte numerique).
DESALIGNED_PROC_FILE=$(mktemp -t monitor_mac_test)
printf '\t102\t1.0\t10\t1.0\tprocD\n' > "$DESALIGNED_PROC_FILE"
PROC_FILE="$DESALIGNED_PROC_FILE"

DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

JSON_OUT=$(emit_json)

assert_eq "document decodable malgre le desalignement" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "champ decale vers power -> null, pas la chaine brute" \
    "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][0]["power"])')"

rm -f "$DESALIGNED_PROC_FILE"

printf '\nJSON : derniere ligne de PROC_FILE sans saut de ligne final\n'

# Piege classique de "while read ... done < fichier" : sans garde, "read"
# echoue silencieusement sur une derniere ligne non terminee par "\n", et le
# corps de la boucle ne s'execute jamais pour elle. Le processus disparait du
# tableau sans qu'aucune erreur ne le signale, et le document reste "valide".
NO_TRAILING_NL_PROC_FILE=$(mktemp -t monitor_mac_test)
printf '67.4\t235\t40.0\t758\t40.0\tWindowServer\n12.0\t999\t5.0\t100\t5.0\tprocX' \
    > "$NO_TRAILING_NL_PROC_FILE"
PROC_FILE="$NO_TRAILING_NL_PROC_FILE"

DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

JSON_OUT=$(emit_json)

assert_eq "document decodable sans saut de ligne final" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "nombre de processus, derniere ligne comprise" "2" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["procs"]))')"

assert_eq "le processus de la derniere ligne est bien present" "procX" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][1]["name"])')"

rm -f "$NO_TRAILING_NL_PROC_FILE"

printf '\nJSON : condition batterie connue, cycles inconnus -> message correct\n'

# Regression de la ronde 1 : en faisant passer BATT_CYCLES de 0 (une mesure)
# a vide (une absence de mesure) pour que le document JSON emette null, le
# message de diagnostic affiche s'est retrouve casse ("apres  cycles",
# double espace, nombre manquant). BATT_HEALTH_DONE=1 empeche analyze()
# d'appeler pour de vrai collect_battery_health() (donc system_profiler) et
# d'ecraser les valeurs forcees ci-dessous.
GUILTY_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$GUILTY_PROC_FILE"
PROC_FILE="$GUILTY_PROC_FILE"
DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

NCPU=8; LOAD1=1.0; LOAD5=1.0; LOAD15=1.0; LOAD_PCT=10
CPU_USER=10; CPU_SYS=5
SWAP_USED_MB=0; SWAP_TOTAL_MB=2048
MEM_PCT=50
BATT_HEALTH_DONE=1
SPEED_LIMIT=50; THERM_LEVEL="modere"; THROTTLE_CAUSE="alimentation"; POWER_SOURCE="batterie"
BATT_PCT=40; BATT_CONDITION="Service Recommended"; BATT_CYCLES=""

analyze

BATT_MSG=""
i=0
while [ "$i" -lt "${#DIAG_CODES[@]}" ]; do
    [ "${DIAG_CODES[$i]}" = "battery_service" ] && BATT_MSG="${DIAG_MSGS[$i]}"
    i=$(( i + 1 ))
done

assert_eq "message batterie sans double espace ni nombre manquant" \
    '  Batterie declaree "Service Recommended" par macOS (nombre de cycles indisponible) : elle ne fournit plus le courant demande, le bridage persistera sur batterie.' \
    "$BATT_MSG"

BATT_CYCLES=1577
BATT_HEALTH_DONE=""
MEM_PCT=50
rm -f "$GUILTY_PROC_FILE"

printf '\n--json sans --no-sudo, stdin ferme : jamais de texte humain sur stdout\n'

# ensure_sudo() peut echouer (pas de ticket sudo en cache, pas de terminal
# pour un mot de passe) : reproduit ici avec stdin ferme. Avant la ronde 1,
# ses trois printf de texte humain partaient sur stdout, donc "--json" sans
# "--no-sudo" ne produisait jamais de document. On ne peut pas presumer de
# l'etat sudo de la machine qui execute ce test (les deux issues sont
# legitimes) : la seule chose a interdire absolument, c'est du texte humain
# sur le flux qu'un programme s'attend a decoder.
NOSUDO_OUT=$("$(dirname "$0")/../monitor_mac.sh" --json </dev/null 2>/dev/null)
if [ -z "$NOSUDO_OUT" ]; then
    NOSUDO_RESULT="ok"
elif printf '%s' "$NOSUDO_OUT" | python3 -m json.tool >/dev/null 2>&1; then
    NOSUDO_RESULT="ok"
else
    NOSUDO_RESULT="texte humain sur stdout"
fi

assert_eq "stdout jamais du texte humain quand sudo est indisponible" "ok" "$NOSUDO_RESULT"

printf '\n%d tests reussis, %d echecs\n\n' "$T_OK" "$T_KO"
[ "$T_KO" -eq 0 ]
