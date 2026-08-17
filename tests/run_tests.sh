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

printf '\nUn diagnostic severe eleve le verdict, quel que soit son emetteur\n'

# Le verdict se derivait d'un accumulateur tenu a la main a cote de chaque
# diag_add. L'appel de "battery_service" (severite 3) avait ete oublie : sur
# cette machine, le document sortait un verdict CORRECT (niveau 1) en portant
# un diagnostic de severite 3 disant que la batterie ne fournit plus le
# courant demande. Le bandeau etait vert clair pendant que le diagnostic
# criait, et une regle d'alerte armee sur "severity >= 2" ne partait jamais.
#
# Ce test prend le scenario exact : un bridage leger (90%, severite 1) et une
# batterie declaree hors service. Le verdict doit suivre le diagnostic le plus
# grave, pas le palier de bridage.
VERDICT_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$VERDICT_PROC_FILE"
PROC_FILE="$VERDICT_PROC_FILE"
DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

NCPU=8; LOAD1=1.0; LOAD5=1.0; LOAD15=1.0; LOAD_PCT=10
CPU_USER=10; CPU_SYS=5
SWAP_USED_MB=0; SWAP_TOTAL_MB=2048
MEM_PCT=50
BATT_HEALTH_DONE=1
SPEED_LIMIT=90; THERM_LEVEL="modere"; THROTTLE_CAUSE="alimentation"; POWER_SOURCE="secteur"
BATT_PCT=89; BATT_CONDITION="Service Recommended"; BATT_CYCLES=1579

analyze

BATT_SEV=""
i=0
while [ "$i" -lt "${#DIAG_CODES[@]}" ]; do
    [ "${DIAG_CODES[$i]}" = "battery_service" ] && BATT_SEV="${DIAG_SEVS[$i]}"
    i=$(( i + 1 ))
done

assert_eq "battery_service est bien emis en severite 3" "3" "$BATT_SEV"
assert_eq "le verdict suit la severite maximale des diagnostics" "3" "$VERDICT_LEVEL"
assert_eq "le libelle suit le meme niveau" "SURCHARGE" "$VERDICT"

# Le pendant du meme invariant : aucun diagnostic emis, aucune elevation. Un
# verdict qui monterait sans diagnostic serait l'autre moitie du defaut.
DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
SPEED_LIMIT=100; THERM_LEVEL="normal"; THROTTLE_CAUSE="aucun"
BATT_CONDITION="Normal"

analyze

assert_eq "machine saine : verdict au niveau 0" "0" "$VERDICT_LEVEL"
assert_eq "machine saine : un seul diagnostic, all_clear" "all_clear" "${DIAG_CODES[0]}"

BATT_CYCLES=1577
BATT_HEALTH_DONE=""
MEM_PCT=50
rm -f "$VERDICT_PROC_FILE"

printf '\n--json sans --no-sudo, stdin ferme : un document, toujours\n'

# ensure_sudo() peut echouer (pas de ticket sudo en cache, pas de terminal
# pour un mot de passe) : reproduit ici avec stdin ferme. La conception place
# "--json" en amont d'une application graphique ("monitor_mac.sh --json ->
# ScriptSource") et pose que cette application est utilisable sans jamais
# taper de mot de passe. Une sortie destinee a un programme ne peut donc pas
# dependre d'une invite interactive : le mode tente l'elevation au mieux et
# poursuit en degrade sinon. Trois exigences, testees separement parce
# qu'elles cassent separement : code de sortie nul, document decodable, et
# jamais de texte humain sur le flux que le programme decode.
JSON_DOC=$("$(dirname "$0")/../monitor_mac.sh" --json </dev/null 2>/dev/null)
JSON_RC=$?

assert_eq "code de sortie nul sans sudo disponible" "0" "$JSON_RC"

assert_eq "document emis meme sans sudo (jamais une sortie vide)" "non vide" \
    "$([ -n "$JSON_DOC" ] && echo "non vide" || echo "vide")"

assert_eq "stdout decodable, jamais du texte humain" "ok" \
    "$(printf '%s' "$JSON_DOC" | python3 -m json.tool >/dev/null 2>&1 \
       && echo ok || echo "vide ou texte humain sur stdout")"

printf '\nContrat JSON : jeu de cles complet (conception 4.1)\n'

# Le contrat de cles n'etait verrouille nulle part : un renommage passait les
# tests et cassait le decodeur Swift. La reference ci-dessous est recopiee du
# schema 4.1 de la conception ; toute cle manquante ET toute cle en trop font
# echouer le test, dans les deux sens. Les cles imbriquees sont aplaties en
# chemins pointes, les elements de tableau sous la forme "procs[].pid".
#
# Le programme python est capture dans une variable puis passe a "python3 -c"
# plutot qu'alimente par "python3 - <<EOF" : avec cette derniere forme, le
# document arrivant par le tube n'atteindrait jamais json.load(sys.stdin),
# puisque stdin porterait alors le programme lui-meme.
CONTRACT_PY=$(cat <<'PY'
import json, sys

REFERENCE = {
    "version", "timestamp",
    "host", "host.ncpu", "host.mem_total_mb", "host.os", "host.arch",
    "cpu", "cpu.busy", "cpu.usr", "cpu.sys", "cpu.idle",
    "load", "load.m1", "load.m5", "load.m15", "load.pct", "load.trend",
    "mem", "mem.used_mb", "mem.total_mb", "mem.wired_mb",
    "mem.compressed_mb", "mem.pct",
    "swap", "swap.used_mb", "swap.total_mb", "swap.pct",
    "throttle", "throttle.speed_limit", "throttle.level", "throttle.cause",
    "throttle.power_source", "throttle.battery", "throttle.battery.pct",
    "throttle.battery.condition", "throttle.battery.cycles",
    "sensors", "sensors.temp_c", "sensors.fan_rpm", "sensors.power_w",
    "sensors.available",
    "procs", "procs[].pid", "procs[].name", "procs[].cpu", "procs[].mem_mb",
    "procs[].power", "procs[].score", "procs[].guilty", "procs[].protected",
    "verdict", "verdict.level", "verdict.label",
    "diagnostics", "diagnostics[].code", "diagnostics[].severity",
    "diagnostics[].message",
}

def walk(node, prefix, out):
    if isinstance(node, dict):
        for key, value in node.items():
            path = key if not prefix else prefix + "." + key
            out.add(path)
            walk(value, path, out)
    elif isinstance(node, list):
        for item in node:
            walk(item, prefix + "[]", out)

found = set()
walk(json.load(sys.stdin), "", found)

missing = sorted(REFERENCE - found)
extra = sorted(found - REFERENCE)
if missing or extra:
    print("manquantes=%s en_trop=%s" % (missing, extra))
else:
    print("conforme")
PY
)
contract_report() { python3 -c "$CONTRACT_PY"; }

# Document de reference construit en memoire : "procs" et "diagnostics"
# doivent etre non vides pour que leurs cles soient observables, et un
# document collecte sur la machine reelle ne le garantit pas.
CONTRACT_PROC_FILE=$(mktemp -t monitor_mac_test)
printf '67.4\t235\t40.0\t758\t40.0\tWindowServer\n' > "$CONTRACT_PROC_FILE"
PROC_FILE="$CONTRACT_PROC_FILE"
DIAG_LINES=""
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
diag_add "throttle" 3 "Le CPU est bride."

NCPU=16; MEM_TOTAL_MB=32768; OSVER="26.6"; ARCH="x86_64"
CPU_BUSY=46.1; CPU_USER=9.82; CPU_SYS=37.8; CPU_IDLE=53.9
LOAD1=3.2; LOAD5=11.0; LOAD15=23.5; LOAD_PCT=20
MEM_USED_MB=22528; MEM_WIRED_MB=3379; MEM_COMP_MB=1434; MEM_PCT=68
SWAP_USED_MB=476; SWAP_TOTAL_MB=2048
SPEED_LIMIT=20; THERM_LEVEL="critique"; THROTTLE_CAUSE="alimentation"
POWER_SOURCE="batterie"; BATT_PCT=26
BATT_CONDITION="Service Recommended"; BATT_CYCLES=1577
TEMP_C=68.32; FAN_RPM=5619; POWER_W=4.41
VERDICT="SURCHARGE"; VERDICT_LEVEL=3

JSON_OUT=$(emit_json)

assert_eq "aucune cle manquante ni en trop" "conforme" \
    "$(printf '%s' "$JSON_OUT" | contract_report)"

# Le document collecte pour de vrai doit satisfaire le meme contrat. Ses deux
# tableaux sont toujours peuples : "diagnostics" porte desormais "all_clear"
# quand tout va bien, et "procs" vient de top - le self-test exige d'ailleurs
# deja au moins trois processus collectes.
assert_eq "document collecte : meme jeu de cles" "conforme" \
    "$(printf '%s' "$JSON_DOC" | contract_report)"

printf '\nContrat JSON : ensembles fermes (conception 4.3)\n'

# Ces champs deviennent des "enum" Swift : une valeur imprevue fait echouer
# le decodage de tout le document. Ils n'etaient verifies qu'au niveau des
# variables du script (self-test), jamais au niveau du document emis.
ENUM_PY=$(cat <<'PY'
import json, sys

SETS = {
    "throttle.level":        {"normal", "modere", "eleve", "critique"},
    "throttle.cause":        {"aucun", "chaleur", "alimentation", "inconnue"},
    "throttle.power_source": {"secteur", "batterie", "inconnue"},
    "load.trend":            {"en hausse", "en baisse", "stable"},
    "verdict.label":         {"SAIN", "CORRECT", "TENDU", "SURCHARGE"},
}

document = json.load(sys.stdin)
bad = []
for path in sorted(SETS):
    node = document
    for part in path.split("."):
        node = node[part]
    if node not in SETS[path]:
        bad.append("%s=%r" % (path, node))

level = document["verdict"]["level"]
if not isinstance(level, int) or isinstance(level, bool) or not 0 <= level <= 3:
    bad.append("verdict.level=%r" % (level,))

for diag in document["diagnostics"]:
    severity = diag["severity"]
    if not isinstance(severity, int) or isinstance(severity, bool) \
       or not 0 <= severity <= 3:
        bad.append("diagnostics[%s].severity=%r" % (diag["code"], severity))

print("conforme" if not bad else " ".join(bad))
PY
)
enum_report() { python3 -c "$ENUM_PY"; }

assert_eq "document de reference : valeurs dans les ensembles fermes" "conforme" \
    "$(printf '%s' "$JSON_OUT" | enum_report)"

assert_eq "document collecte : valeurs dans les ensembles fermes" "conforme" \
    "$(printf '%s' "$JSON_DOC" | enum_report)"

printf '\nHorodatage au format RFC 3339 (decalage avec deux-points)\n'

# "date +%z" rend "+0200" ; la conception et RFC 3339 veulent "+02:00". Les
# decodeurs Swift tolerent les deux, un parseur strict refuse le premier.
TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'

assert_eq "document de reference : decalage horaire au format +HH:MM" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -c "
import json, re, sys
print('ok' if re.match(r'$TS_RE', json.load(sys.stdin)['timestamp']) else 'format non conforme')")"

assert_eq "document collecte : decalage horaire au format +HH:MM" "ok" \
    "$(printf '%s' "$JSON_DOC" | python3 -c "
import json, re, sys
print('ok' if re.match(r'$TS_RE', json.load(sys.stdin)['timestamp']) else 'format non conforme')")"

printf '\nCurseur : civis et cnorm toujours sur stderr\n'

# "tput civis" (masquer) et "tput cnorm" (restaurer) sont les deux moities
# d'une meme operation : les separer entre stdout et stderr rendait la paire
# dissymetrique, et "./monitor_mac.sh 2>/dev/null" puis "q" laissait le
# terminal sans curseur. Un test statique plutot qu'un test d'execution : le
# mode temps reel exige un terminal, que le harnais de test n'a pas.
STRAY_CURSOR=$(grep -n 'tput c\(norm\|ivis\)' \
    "$(dirname "$0")/../monitor_mac.sh" | grep -v '>&2' | tr '\n' ' ')

assert_eq "aucun civis/cnorm hors de stderr" "" "$STRAY_CURSOR"

printf '\nCapteurs : disponibilite deduite des trois mesures, pas de la seule temperature\n'

# collect_thermal parse trois capteurs independamment et leurs formats
# varient selon le materiel. Une machine qui expose le regime ventilateur
# sans la temperature tient de vraies mesures : annoncer "available": false
# ferait proposer "activer les capteurs" a une application qui lit deja des
# valeurs.
SENSORS_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$SENSORS_PROC_FILE"
PROC_FILE="$SENSORS_PROC_FILE"

TEMP_C=""; FAN_RPM=2400; POWER_W=12.5
JSON_OUT=$(emit_json)

assert_eq "temperature absente mais ventilateur mesure : available" "True" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["available"])')"

assert_eq "temperature absente mais ventilateur mesure : temp_c null" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["temp_c"])')"

assert_eq "temperature absente mais ventilateur mesure : fan_rpm conserve" "2400" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["fan_rpm"])')"

TEMP_C=""; FAN_RPM=""; POWER_W=""
JSON_OUT=$(emit_json)

assert_eq "aucune des trois mesures : available false" "False" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["sensors"]["available"])')"

# La meme definition sert au self-test : une fonction, deux lecteurs.
TEMP_C=""; FAN_RPM=""; POWER_W=4.41
assert_eq "sensors_available : vraie sur la seule puissance" "disponible" \
    "$(sensors_available && echo disponible || echo indisponible)"

TEMP_C=""; FAN_RPM=""; POWER_W=""
assert_eq "sensors_available : fausse quand les trois manquent" "indisponible" \
    "$(sensors_available && echo disponible || echo indisponible)"

TEMP_C=68.32; FAN_RPM=5619; POWER_W=4.41
rm -f "$SENSORS_PROC_FILE"

printf '\nJSON : pid passe par une garde entiere\n'

# "pid" etait insere brut. Deux issues distinctes : du texte non quote casse
# tout le document, et "pid": 1.0 est du JSON valide qu'un "Int" Swift
# refuse - JSONDecoder abandonne alors le document entier, pas ce seul champ.
assert_eq "json_int_or_null : entier tel quel" "42" "$(json_int_or_null '42')"
assert_eq "json_int_or_null : flottant tronque vers l entier" "1" "$(json_int_or_null '1.0')"
assert_eq "json_int_or_null : flottant non entier tronque" "3" "$(json_int_or_null '3.9')"
assert_eq "json_int_or_null : texte -> null" "null" "$(json_int_or_null 'procD')"
assert_eq "json_int_or_null : chaine vide -> null" "null" "$(json_int_or_null '')"

PID_PROC_FILE=$(mktemp -t monitor_mac_test)
printf '10.0\t1.0\t1.0\t10\t1.0\tprocFlottant\n'  >  "$PID_PROC_FILE"
printf '10.0\tprocX\t1.0\t10\t1.0\tprocTexte\n'   >> "$PID_PROC_FILE"
PROC_FILE="$PID_PROC_FILE"
DIAG_LINES=""; DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

JSON_OUT=$(emit_json)

assert_eq "document decodable malgre un pid textuel" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "pid flottant emis en entier, pas en 1.0" "1 <class 'int'>" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; p=json.load(sys.stdin)["procs"][0]["pid"]; print(p, type(p))')"

assert_eq "pid textuel emis en null, pas en chaine brute" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][1]["pid"])')"

rm -f "$PID_PROC_FILE"

printf '\nJSON : speed_limit, swap.pct et verdict.level sous garde numerique\n'

GUARD_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$GUARD_PROC_FILE"
PROC_FILE="$GUARD_PROC_FILE"
DIAG_LINES=""; DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

SPEED_LIMIT_SAVE="$SPEED_LIMIT"; VERDICT_LEVEL_SAVE="$VERDICT_LEVEL"
SPEED_LIMIT="n/d"; VERDICT_LEVEL=""
JSON_OUT=$(emit_json)

assert_eq "document decodable avec speed_limit et verdict.level non numeriques" "ok" \
    "$(printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "speed_limit non numerique -> null" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["speed_limit"])')"

assert_eq "verdict.level vide -> null" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"]["level"])')"

SPEED_LIMIT="$SPEED_LIMIT_SAVE"; VERDICT_LEVEL="$VERDICT_LEVEL_SAVE"
rm -f "$GUARD_PROC_FILE"

printf '\nSeverite du bridage : meme echelle a trois paliers que le verdict\n'

# "tsev" n'avait que deux paliers (<=40 -> 3, sinon 2) alors que le calcul de
# "severity" en a trois. Un bridage a 90% donnait donc verdict CORRECT (1) et
# diagnostics de severite 2 : une regle d'alerte armee sur "severity >= 2"
# se serait declenchee sous un bandeau vert.
TSEV_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$TSEV_PROC_FILE"
PROC_FILE="$TSEV_PROC_FILE"

# Base saine : seul le bridage varie d'un palier a l'autre.
NCPU=8; LOAD1=1.0; LOAD5=1.0; LOAD15=1.0; LOAD_PCT=10
CPU_USER=10; CPU_SYS=5
SWAP_USED_MB=0; SWAP_TOTAL_MB=2048
MEM_PCT=50
THROTTLE_CAUSE="chaleur"; THERM_LEVEL="modere"; POWER_SOURCE="secteur"
BATT_HEALTH_DONE=1

max_diag_severity() {
    local i=0 max=0
    while [ "$i" -lt "${#DIAG_SEVS[@]}" ]; do
        [ "${DIAG_SEVS[$i]}" -gt "$max" ] && max="${DIAG_SEVS[$i]}"
        i=$(( i + 1 ))
    done
    printf '%s' "$max"
}

SPEED_LIMIT=90; analyze
assert_eq "bridage 90% : verdict 1, severite max 1" "1/1" \
    "$VERDICT_LEVEL/$(max_diag_severity)"

SPEED_LIMIT=60; analyze
assert_eq "bridage 60% : verdict 2, severite max 2" "2/2" \
    "$VERDICT_LEVEL/$(max_diag_severity)"

SPEED_LIMIT=30; analyze
assert_eq "bridage 30% : verdict 3, severite max 3" "3/3" \
    "$VERDICT_LEVEL/$(max_diag_severity)"

SPEED_LIMIT=100; THROTTLE_CAUSE="aucun"; THERM_LEVEL="normal"
BATT_HEALTH_DONE=""
rm -f "$TSEV_PROC_FILE"

printf '\nDiagnostics : aucun verdict sans explication, aucun texte hors diag_add\n'

DIAG_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$DIAG_PROC_FILE"
PROC_FILE="$DIAG_PROC_FILE"
NCPU=8; LOAD1=1.0; LOAD5=1.0; LOAD15=1.0; LOAD_PCT=10
CPU_USER=10; CPU_SYS=5
SPEED_LIMIT=100; THERM_LEVEL="normal"; THROTTLE_CAUSE="aucun"; POWER_SOURCE="secteur"
SWAP_USED_MB=0; SWAP_TOTAL_MB=2048
MEM_PCT=50
VERDICT_LEVEL=0

# Machine saine : "Rien a signaler" alimentait DIAG_LINES directement, hors
# de diag_add. Le terminal l'affichait, le document JSON emettait
# "diagnostics": []. Le texte affiche doit rester identique au caractere pres.
analyze
JSON_OUT=$(emit_json)

assert_eq "machine saine : texte d affichage inchange" \
    "Rien a signaler : ressources et thermique dans le vert.\n" "$DIAG_LINES"

assert_eq "machine saine : diagnostic all_clear emis" "all_clear" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["diagnostics"][0]["code"])')"

assert_eq "machine saine : severite 0" "0" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["diagnostics"][0]["severity"])')"

assert_eq "machine saine : un seul diagnostic" "1" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["diagnostics"]))')"

# Memoire entre 80 et 89% : ce palier montait "severity" a 1 sans aucun
# diag_add, donc verdict CORRECT avec "diagnostics": [] - un etat non vert
# que rien n'expliquait.
MEM_PCT=85
analyze
JSON_OUT=$(emit_json)

assert_eq "memoire a 85% : verdict CORRECT" "1/CORRECT" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("%s/%s" % (d["verdict"]["level"], d["verdict"]["label"]))')"

assert_eq "memoire a 85% : le verdict est explique" "mem_pressure/1" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin)["diagnostics"]; print("/".join("%s/%s" % (x["code"], x["severity"]) for x in d))')"

MEM_PCT=50
rm -f "$DIAG_PROC_FILE"

printf '\nDerniere ligne sans saut de ligne : les trois lecteurs de PROC_FILE\n'

# count_guilty alimente le diagnostic "guilty_procs", donc "diagnostics" ET
# "verdict.level". Sans la garde, un unique processus coupable en derniere
# ligne etait annonce "guilty": true dans "procs" tout en etant absent des
# diagnostics, et render_procs ne l'affichait pas non plus.
TAIL_PROC_FILE=$(mktemp -t monitor_mac_test)
printf '10.0\t235\t5.0\t100\t5.0\tprocPremier\n99.0\t999\t99.0\t100\t9.0\tprocDernier' \
    > "$TAIL_PROC_FILE"
PROC_FILE="$TAIL_PROC_FILE"
DIAG_LINES=""; DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

assert_eq "count_guilty compte la derniere ligne" "1" "$(count_guilty)"

assert_eq "render_procs affiche la derniere ligne" "1" \
    "$(render_procs | grep -c 'procDernier')"

assert_eq "emit_json liste la derniere ligne" "procDernier" \
    "$(emit_json | python3 -c 'import json,sys; print(json.load(sys.stdin)["procs"][1]["name"])')"

rm -f "$TAIL_PROC_FILE"

printf '\nBatterie : sante lue en mode JSON quel que soit le bridage\n'

# collect_battery_health n'etait appelee que depuis les branches de bridage :
# sur une machine saine, "condition" et "cycles" restaient nuls, et la regle
# d'alerte "battery_service" de la conception ne pouvait structurellement se
# declencher qu'une fois le processeur deja bride. Les trois collectes sont
# remplacees ici pour que le test ne depende ni de top ni de system_profiler :
# ce qui est verifie, c'est que run_json appelle bien collect_battery_health.
BATTERY_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$BATTERY_PROC_FILE"
PROC_FILE="$BATTERY_PROC_FILE"
DIAG_LINES=""; DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
SPEED_LIMIT=100; THERM_LEVEL="normal"; THROTTLE_CAUSE="aucun"
BATT_CONDITION=""; BATT_CYCLES=""

BATTERY_JSON=$(
    collect_all()            { :; }
    analyze()                { :; }
    collect_battery_health() { BATT_CONDITION="Normal"; BATT_CYCLES=12; }
    run_json
)

assert_eq "run_json lit la sante batterie sans bridage : condition" "Normal" \
    "$(printf '%s' "$BATTERY_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["condition"])')"

assert_eq "run_json lit la sante batterie sans bridage : cycles" "12" \
    "$(printf '%s' "$BATTERY_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["cycles"])')"

# Une chaine absente vaut null, comme les nombres : "" et null designaient la
# meme lecture ratee sous deux formes que l'application devait tester toutes
# les deux.
BATT_CONDITION=""; BATT_CYCLES=""
JSON_OUT=$(emit_json)

assert_eq "condition non lue -> null, pas chaine vide" "None" \
    "$(printf '%s' "$JSON_OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["throttle"]["battery"]["condition"])')"

assert_eq "json_str_or_null : chaine presente -> chaine quotee" '"Replace Now"' \
    "$(json_str_or_null 'Replace Now')"

assert_eq "json_str_or_null : chaine vide -> null" 'null' "$(json_str_or_null '')"

assert_eq "json_str_or_null : echappe comme json_escape" '"dit \"bonjour\""' \
    "$(json_str_or_null 'dit "bonjour"')"

BATT_CONDITION="Service Recommended"; BATT_CYCLES=1577
rm -f "$BATTERY_PROC_FILE"

printf '\nload.trend echappe comme toute autre chaine\n'

# Seul champ chaine insere sans json_escape, alors que la regle est appliquee
# partout ailleurs. L'ensemble ferme le rendait sans risque immediat, mais
# l'exception etait un piege pour la prochaine modification. load_trend est
# remplacee dans un sous-shell : sa valeur reelle appartient a un ensemble
# ferme, donc aucun etat machine ne pourrait produire ce cas.
TREND_PROC_FILE=$(mktemp -t monitor_mac_test); : > "$TREND_PROC_FILE"
PROC_FILE="$TREND_PROC_FILE"
DIAG_LINES=""; DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

TREND_JSON=$(
    load_trend() { printf 'dit "bonjour"'; }
    emit_json
)

assert_eq "document decodable avec une tendance contenant un guillemet" "ok" \
    "$(printf '%s' "$TREND_JSON" | python3 -m json.tool >/dev/null 2>&1 && echo ok || echo invalide)"

assert_eq "tendance restituee a l identique apres decodage" 'dit "bonjour"' \
    "$(printf '%s' "$TREND_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin)["load"]["trend"])')"

rm -f "$TREND_PROC_FILE"

printf '\ncollect_top refuse de travailler sans PROC_FILE\n'

# En mode bibliotheque, appeler collect_top avant d'affecter PROC_FILE
# creait ".names" et ".raw" dans le repertoire courant - la racine du depot.
COLLECT_GUARD_DIR=$(mktemp -d -t monitor_mac_guard)
COLLECT_GUARD_RC=$(
    cd "$COLLECT_GUARD_DIR" || exit 99
    PROC_FILE=""
    collect_top >/dev/null 2>&1
    printf '%s' "$?"
)

assert_eq "collect_top sort en erreur sans PROC_FILE" "1" "$COLLECT_GUARD_RC"

assert_eq "collect_top n ecrit rien dans le repertoire courant" "" \
    "$(ls -A "$COLLECT_GUARD_DIR")"

rmdir "$COLLECT_GUARD_DIR"

printf '\n%d tests reussis, %d echecs\n\n' "$T_OK" "$T_KO"
[ "$T_KO" -eq 0 ]
