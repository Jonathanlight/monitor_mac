#!/bin/bash
#
# monitor_mac.sh - Moniteur systeme facon htop pour macOS
#
# Analyse memoire / processeur / energie / thermique, identifie les processus
# qui surchargent la machine et propose de les arreter.
#
# Usage : sudo ./monitor_mac.sh [options]
#
# Compatible bash 3.2 (bash livre avec macOS) - pas de tableaux associatifs,
# pas de ${var^^}, pas de mapfile.

set -u

VERSION="1.0.0"

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

INTERVAL=2          # secondes entre deux rafraichissements
TOP_N=10            # nombre de processus affiches
USE_COLOR=1
MODE="tui"          # tui | report | selftest | json
SORT_KEY="score"    # score | cpu | mem | power

# Un echantillon powermetrics est pris toutes les THERMAL_EVERY frames.
# powermetrics coute lui-meme du CPU : inutile de l'appeler a chaque frame,
# la temperature ne bouge pas assez vite pour que ce soit visible.
THERMAL_EVERY=3

# Seuils de detection d'un processus "coupable".
# Calibres pour designer ce qui vaut la peine d'etre arrete, pas pour compter
# les processus actifs : 50% de CPU soutenu se sent a l'usage, 2 Go resident
# pese sur une machine deja tendue.
THRESH_SCORE=50     # score composite (voir la construction dans collect_top)
THRESH_CPU=50       # % CPU brut (100 = un coeur entier sature)
THRESH_MEM_MB=2048  # 2 Go de memoire residente

# ---------------------------------------------------------------------------
# Processus systeme dont l'arret casse la session ou le systeme.
# kill -9 sur WindowServer deconnecte la session graphique immediatement ;
# sur launchd (PID 1) le noyau panique. Cette liste est un refus dur.
# ---------------------------------------------------------------------------

is_protected() {
    local name="$1" pid="$2"

    [ "$pid" = "0" ] && return 0
    [ "$pid" = "1" ] && return 0
    [ "$pid" = "$$" ] && return 0

    case "$name" in
        kernel_task|launchd|WindowServer|loginwindow|logind|SystemUIServer)
            return 0 ;;
        mds|mds_stores|mdworker*|mdsync*)
            return 0 ;;
        coreaudiod|bluetoothd|securityd|opendirectoryd|configd|notifyd)
            return 0 ;;
        distnoted|cfprefsd|diskarbitrationd|powerd|hidd|kextd|nsurlsessiond)
            return 0 ;;
        Dock|Finder|Spotlight|ControlCenter|UserEventAgent|runningboardd)
            return 0 ;;
        sudo|bash|zsh|sh|login|Terminal|iTerm2|sshd)
            return 0 ;;
        *)
            return 1 ;;
    esac
}

# ---------------------------------------------------------------------------
# Couleurs
# ---------------------------------------------------------------------------

# Effacement de la fin de ligne. Independant de --no-color : ce n'est pas une
# couleur mais un deplacement de curseur, et le mode temps reel en a besoin
# meme en monochrome pour effacer les restes de la frame precedente.
EOL=$'\033[K'

setup_colors() {
    if [ "$USE_COLOR" = "1" ] && [ -t 1 ]; then
        C_RESET=$'\033[0m'; C_BOLD=$'\033[1m';  C_DIM=$'\033[2m'
        C_RED=$'\033[31m';  C_GRN=$'\033[32m';  C_YLW=$'\033[33m'
        C_BLU=$'\033[34m';  C_MAG=$'\033[35m';  C_CYN=$'\033[36m'
        C_WHT=$'\033[37m';  C_BRED=$'\033[91m'; C_BGRN=$'\033[92m'
    else
        C_RESET=""; C_BOLD=""; C_DIM=""; C_RED=""; C_GRN=""; C_YLW=""
        C_BLU=""; C_MAG=""; C_CYN=""; C_WHT=""; C_BRED=""; C_BGRN=""
    fi
}

# Couleur selon un pourcentage : vert < 60 < jaune < 85 < rouge
color_pct() {
    local v="${1%%.*}"
    [ -z "$v" ] && v=0
    if   [ "$v" -ge 85 ]; then printf '%s' "$C_BRED"
    elif [ "$v" -ge 60 ]; then printf '%s' "$C_YLW"
    else                       printf '%s' "$C_GRN"
    fi
}

# ---------------------------------------------------------------------------
# Utilitaires
# ---------------------------------------------------------------------------

# Convertit "1234K" / "123M" / "2.1G" / "1T" en megaoctets (entier)
to_mb() {
    printf '%s' "$1" | awk '
    {
        v = $0
        gsub(/[+-]$/, "", v)                 # top suffixe la memoire par + ou -
        unit = substr(v, length(v), 1)
        num  = substr(v, 1, length(v) - 1)
        if      (unit == "K" || unit == "k") printf "%d", num / 1024
        else if (unit == "M" || unit == "m") printf "%d", num
        else if (unit == "G" || unit == "g") printf "%d", num * 1024
        else if (unit == "T" || unit == "t") printf "%d", num * 1024 * 1024
        else                                 printf "%d", v / 1048576
    }'
}

# Formate des megaoctets en chaine lisible
fmt_mb() {
    awk -v m="$1" 'BEGIN {
        if (m >= 1024) printf "%.1fG", m / 1024
        else           printf "%dM", m
    }'
}

# Echappe une chaine pour l'insertion dans un document JSON.
#
# Les noms de processus viennent de "top" et de "ps" : ce sont des chaines non
# maitrisees, qui peuvent contenir un guillemet, un antislash, un saut de
# ligne ou un octet de controle brut (sequence ANSI, argv forge). Un seul
# caractere non echappe rend tout le document illisible, voire invalide au
# sens JSON, pour le consommateur.
#
# L'ordre des substitutions n'est pas negociable : l'antislash d'abord, sinon
# les antislashs introduits par l'echappement des guillemets seraient echappes
# a leur tour. awk et non sed : le sed de macOS n'interprete pas les sequences
# d'echappement dans un remplacement.
#
# RS="\0" force awk a lire toute l'entree comme un seul enregistrement : la
# separation par defaut sur "\n" ferait disparaitre silencieusement les sauts
# de ligne reels au lieu de les echapper. Un octet nul ne peut de toute facon
# pas transiter dans une variable bash, donc seuls les octets 0x01-0x1F sont
# a couvrir. La table ctrl[] est construite une fois en BEGIN plutot que
# d'enumerer les cas dans la boucle. Les formes courtes normalisees par JSON
# (\b \f \n \r \t) sont ecrites apres la boucle 1-31 pour l'emporter sur la
# forme generique \uXXXX.
#
# "${1:-}" protege l'appel sans argument sous set -u.
json_escape() {
    printf '%s' "${1:-}" | awk '
        BEGIN {
            RS = "\0"
            for (i = 1; i <= 31; i++) {
                ctrl[sprintf("%c", i)] = sprintf("\\u%04x", i)
            }
            ctrl[sprintf("%c", 8)]  = "\\b"
            ctrl[sprintf("%c", 9)]  = "\\t"
            ctrl[sprintf("%c", 10)] = "\\n"
            ctrl[sprintf("%c", 12)] = "\\f"
            ctrl[sprintf("%c", 13)] = "\\r"
        }
        {
            gsub(/\\/, "\\\\")
            gsub(/"/,  "\\\"")
            out = ""
            for (i = 1; i <= length($0); i++) {
                c = substr($0, i, 1)
                if (c in ctrl) out = out ctrl[c]
                else           out = out c
            }
            printf "%s", out
        }
    '
}

# Barre de progression : bar <pourcentage> <largeur>
bar() {
    local pct="${1%%.*}" width="$2" ch="${3:-|}"
    [ -z "$pct" ] && pct=0
    [ "$pct" -lt 0 ] && pct=0
    [ "$pct" -gt 100 ] && pct=100

    local filled=$(( pct * width / 100 ))
    local empty=$(( width - filled ))
    local col; col=$(color_pct "$pct")

    printf '%s' "$C_DIM["
    printf '%s' "$col"
    local i=0
    while [ $i -lt $filled ]; do printf '%s' "$ch"; i=$((i + 1)); done
    printf '%s' "$C_DIM"
    i=0
    while [ $i -lt $empty ]; do printf '.'; i=$((i + 1)); done
    printf '%s' "]$C_RESET"
}

# Barre CPU en deux segments : temps utilisateur puis temps noyau.
#
# Une barre unique cache le rapport entre les deux, or c'est lui qui porte le
# diagnostic. Un CPU a 90% dont 80 en usr, c'est du travail utile : des
# applications qui calculent. Le meme 90% dont 75 en sys, c'est la machine qui
# se debat - fork/exec en boucle, attente disque, ou bridage thermique. Meme
# chiffre, deux pannes sans rapport. La barre doit les distinguer a l'oeil.
bar_cpu() {
    local usr="${1%%.*}" sys="${2%%.*}" width="$3"
    [ -z "$usr" ] && usr=0
    [ -z "$sys" ] && sys=0
    [ "$usr" -lt 0 ] && usr=0
    [ "$sys" -lt 0 ] && sys=0

    local total=$(( usr + sys ))
    # Au-dela de 100 on rabote la part noyau : c'est elle qui deborde quand top
    # arrondit, et mieux vaut sous-estimer sys que faire deborder la barre.
    [ "$total" -gt 100 ] && sys=$(( 100 - usr )) && total=100
    [ "$sys" -lt 0 ] && sys=0

    local fu=$(( usr * width / 100 ))
    local ft=$(( total * width / 100 ))
    local fs=$(( ft - fu ))
    local empty=$(( width - ft ))

    printf '%s' "$C_DIM["
    local i=0
    printf '%s' "$(color_pct "$total")"
    while [ $i -lt $fu ]; do printf '|'; i=$((i + 1)); done
    # Le noyau en magenta : une couleur qui n'apparait nulle part ailleurs dans
    # l'interface, donc impossible a confondre avec un seuil d'alerte.
    printf '%s' "$C_MAG"
    i=0
    while [ $i -lt $fs ]; do printf '#'; i=$((i + 1)); done
    printf '%s' "$C_DIM"
    i=0
    while [ $i -lt $empty ]; do printf '.'; i=$((i + 1)); done
    printf '%s' "]$C_RESET"
}

# Tendance de la charge : compare la moyenne 1 min a celle sur 15 min.
# Le seuil de 15% evite de qualifier de "hausse" le bruit normal d'une machine
# stable. Sort un mot, pas une fleche : lisible sans legende.
load_trend() {
    awk -v a="$LOAD1" -v b="$LOAD15" 'BEGIN {
        if (b <= 0) { print "stable"; exit }
        if (a > b * 1.15) { print "en hausse"; exit }
        if (a < b * 0.85) { print "en baisse"; exit }
        print "stable"
    }'
}

# Largeur du terminal, avec repli si tput echoue
term_width() {
    local w
    w=$(tput cols 2>/dev/null) || w=80
    [ -z "$w" ] && w=80
    [ "$w" -lt 60 ] && w=60
    printf '%s' "$w"
}

hr() {
    local w; w=$(term_width)
    printf '%s' "$C_DIM"
    local i=0
    while [ $i -lt $w ]; do printf '\xe2\x94\x80'; i=$((i + 1)); done
    printf '%s' "$C_RESET"
}

# ---------------------------------------------------------------------------
# Etat global (bash 3.2 : variables simples, pas de tableaux associatifs)
# ---------------------------------------------------------------------------

NCPU=0; MEM_TOTAL_MB=0; MODEL=""; OSVER=""; ARCH=""
CPU_USER=0; CPU_SYS=0; CPU_IDLE=100; CPU_BUSY=0
LOAD1=0; LOAD5=0; LOAD15=0; LOAD_PCT=0
MEM_USED_MB=0; MEM_FREE_MB=0; MEM_WIRED_MB=0; MEM_COMP_MB=0; MEM_PCT=0
SWAP_USED_MB=0; SWAP_TOTAL_MB=0
SPEED_LIMIT=100; THERM_LEVEL="normal"; THROTTLE_CAUSE="aucun"
POWER_SOURCE="inconnue"; BATT_PCT=""; BATT_CONDITION=""; BATT_CYCLES=""
BATT_HEALTH_DONE=""
TEMP_C=""; FAN_RPM=""; POWER_W=""
PROC_FILE=""
FRAME=0

collect_static() {
    NCPU=$(sysctl -n hw.logicalcpu 2>/dev/null || echo 1)
    local bytes; bytes=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
    MEM_TOTAL_MB=$(( bytes / 1048576 ))
    MODEL=$(sysctl -n hw.model 2>/dev/null || echo "Mac")
    OSVER=$(sw_vers -productVersion 2>/dev/null || echo "?")
    ARCH=$(uname -m)
    CPU_BRAND=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo "?")
}

# ---------------------------------------------------------------------------
# Collecte : un seul appel a top alimente CPU, memoire et processus.
#
# top -l 2 est obligatoire : le premier echantillon de macOS rapporte le CPU
# cumule depuis le boot, il est donc toujours faux. On garde le second.
# ---------------------------------------------------------------------------

collect_top() {
    # Sans PROC_FILE, les redirections vers "$PROC_FILE.names" et
    # "$PROC_FILE.raw" plus bas s'ecriraient dans ".names" et ".raw", au sein
    # du repertoire courant - la racine du depot quand le script est source en
    # mode bibliotheque et que collect_top est appelee avant l'affectation de
    # PROC_FILE. Refuser de travailler est la seule reponse juste : ecrire
    # ailleurs que dans le fichier temporaire prevu produirait des fichiers
    # que personne ne nettoie et un PROC_FILE vide que les lecteurs
    # interpreteraient comme "aucun processus".
    if [ -z "${PROC_FILE:-}" ]; then
        printf 'collect_top : PROC_FILE non defini, collecte annulee.\n' >&2
        return 1
    fi

    local raw
    raw=$(top -l 2 -o cpu -n "$((TOP_N + 15))" -s 1 \
              -stats pid,command,cpu,mem,power 2>/dev/null)
    [ -z "$raw" ] && return 1

    # --- CPU (derniere occurrence = second echantillon) ---
    local cpuline
    cpuline=$(printf '%s\n' "$raw" | grep '^CPU usage' | tail -1)
    if [ -n "$cpuline" ]; then
        CPU_USER=$(printf '%s' "$cpuline" | awk '{gsub(/%/,"",$3); print $3+0}')
        CPU_SYS=$(printf  '%s' "$cpuline" | awk '{gsub(/%/,"",$5); print $5+0}')
        CPU_IDLE=$(printf '%s' "$cpuline" | awk '{gsub(/%/,"",$7); print $7+0}')
        CPU_BUSY=$(awk -v i="$CPU_IDLE" 'BEGIN { printf "%.1f", 100 - i }')
    fi

    # --- Charge moyenne, ramenee au nombre de threads ---
    local loadline
    loadline=$(printf '%s\n' "$raw" | grep '^Load Avg' | tail -1)
    if [ -n "$loadline" ]; then
        # "Load Avg: 50.91, 61.43, 75.94" -> 1 min, 5 min, 15 min.
        # Les trois valeurs comptent plus que la premiere : c'est leur ecart qui
        # dit si la machine se degage ou s'enfonce. Une charge de 50 qui vient
        # de 75 est une machine qui guerit ; la meme qui vient de 20 est une
        # machine qui part en vrille.
        LOAD1=$(printf  '%s' "$loadline" | awk '{gsub(/,/,"",$3); print $3+0}')
        LOAD5=$(printf  '%s' "$loadline" | awk '{gsub(/,/,"",$4); print $4+0}')
        LOAD15=$(printf '%s' "$loadline" | awk '{gsub(/,/,"",$5); print $5+0}')
        LOAD_PCT=$(awk -v l="$LOAD1" -v n="$NCPU" \
                       'BEGIN { printf "%d", (n > 0 ? l / n * 100 : 0) }')
    fi

    # --- Memoire : "PhysMem: 20G used (3525M wired, 1821M compressor), 12G unused." ---
    local memline
    memline=$(printf '%s\n' "$raw" | grep '^PhysMem' | tail -1)
    if [ -n "$memline" ]; then
        local used_raw free_raw wired_raw comp_raw
        used_raw=$(printf  '%s' "$memline" | awk '{print $2}')
        wired_raw=$(printf '%s' "$memline" | sed -n 's/.*(\([^ ]*\) wired.*/\1/p')
        comp_raw=$(printf  '%s' "$memline" | sed -n 's/.*, \([^ ]*\) compressor.*/\1/p')
        free_raw=$(printf  '%s' "$memline" | sed -n 's/.*), \([^ ]*\) unused.*/\1/p')

        MEM_USED_MB=$(to_mb "$used_raw")
        [ -n "$wired_raw" ] && MEM_WIRED_MB=$(to_mb "$wired_raw")
        [ -n "$comp_raw" ]  && MEM_COMP_MB=$(to_mb "$comp_raw")
        [ -n "$free_raw" ]  && MEM_FREE_MB=$(to_mb "$free_raw")

        if [ "$MEM_TOTAL_MB" -gt 0 ]; then
            MEM_PCT=$(( MEM_USED_MB * 100 / MEM_TOTAL_MB ))
        fi
    fi

    # --- Processus ---
    # top tronque COMMAND a ~15 caracteres ("Google Chrome He"), ce qui rend
    # les processus indistinguables. On recupere le vrai nom depuis ps en un
    # seul appel, indexe par PID, et on l'injecte dans le parsing.
    ps -Awwo pid=,comm= 2>/dev/null \
        | awk '{ pid = $1; $1 = ""; sub(/^ +/, "")
                 n = $0; sub(/.*\//, "", n)
                 if (n != "") printf "%s\t%s\n", pid, n }' > "$PROC_FILE.names"

    # Le nom peut contenir des espaces ("Spotify Helper"), donc on lit depuis
    # la fin : $NF=power, $(NF-1)=mem, $(NF-2)=cpu, $1=pid, le reste = nom.
    printf '%s\n' "$raw" \
        | awk '/^ *[0-9]+ +/ { print }' \
        | tail -n "$((TOP_N + 15))" \
        | awk -v ncpu="$NCPU" -v memtot="$MEM_TOTAL_MB" \
              -v namefile="$PROC_FILE.names" '
        BEGIN {
            FS_SAVE = FS
            while ((getline line < namefile) > 0) {
                tab = index(line, "\t")
                if (tab > 0) realname[substr(line, 1, tab - 1) + 0] = substr(line, tab + 1)
            }
            close(namefile)
        }
        function tomb(v,   unit, num) {
            gsub(/[+-]$/, "", v)
            unit = substr(v, length(v), 1)
            num  = substr(v, 1, length(v) - 1)
            if      (unit ~ /[Kk]/) return num / 1024
            else if (unit ~ /[Mm]/) return num
            else if (unit ~ /[Gg]/) return num * 1024
            else if (unit ~ /[Tt]/) return num * 1024 * 1024
            return v / 1048576
        }
        NF >= 5 {
            pid = $1 + 0
            if (pid <= 0 && $1 != "0") next
            pow = $NF + 0
            mem = tomb($(NF-1))
            cpu = $(NF-2) + 0
            name = ""
            for (i = 2; i <= NF - 3; i++) name = name (i > 2 ? " " : "") $i
            if (pid in realname && realname[pid] != "") name = realname[pid]
            if (name == "") next

            # Score composite, exprime en "equivalent CPU%" :
            #   CPU brut + 10 points par Go resident + la moitie de l impact energie
            score = cpu + (mem / 1024) * 10 + pow * 0.5
            printf "%.1f\t%d\t%.1f\t%.0f\t%.1f\t%s\n", score, pid, cpu, mem, pow, name
        }' > "$PROC_FILE.raw"

    # Tri selon la cle demandee
    local col
    case "$SORT_KEY" in
        cpu)   col=3 ;;
        mem)   col=4 ;;
        power) col=5 ;;
        *)     col=1 ;;
    esac
    sort -t "$(printf '\t')" -k "${col}","${col}" -rn "$PROC_FILE.raw" \
        | head -n "$TOP_N" > "$PROC_FILE"
}

collect_swap() {
    local line
    line=$(sysctl -n vm.swapusage 2>/dev/null)
    [ -z "$line" ] && return 0
    SWAP_TOTAL_MB=$(printf '%s' "$line" | awk '{gsub(/M/,"",$3); print int($3)}')
    SWAP_USED_MB=$(printf  '%s' "$line" | awk '{gsub(/M/,"",$6); print int($6)}')
}

# CPU_Speed_Limit < 100 signifie que macOS bride le processeur. La chaleur en
# est la cause la plus connue, mais pas la seule : une batterie usee qui ne
# fournit plus le courant crete fait brider tout autant, sans que la machine
# soit chaude. Les deux pannes n'ont rien a voir - l'une se soigne en nettoyant
# les ventilateurs, l'autre en branchant le chargeur ou en changeant la
# batterie - donc on ne conclut pas a la chaleur sans l'avoir verifie.
#
# pmset -g therm tranche : il enregistre un niveau d'alerte thermique quand
# c'est la temperature qui commande. Pas d'alerte + bridage + machine sur
# batterie = probleme d'alimentation, pas de refroidissement.
collect_throttle() {
    local out
    out=$(pmset -g therm 2>/dev/null)
    [ -z "$out" ] && return 0

    local sl
    sl=$(printf '%s\n' "$out" | awk '/CPU_Speed_Limit/ { print $3+0 }' | tail -1)
    [ -n "$sl" ] && SPEED_LIMIT="$sl"

    if   [ "$SPEED_LIMIT" -le 40 ]; then THERM_LEVEL="critique"
    elif [ "$SPEED_LIMIT" -le 70 ]; then THERM_LEVEL="eleve"
    elif [ "$SPEED_LIMIT" -lt 100 ]; then THERM_LEVEL="modere"
    else                                 THERM_LEVEL="normal"
    fi

    # Source d'alimentation et charge restante.
    local batt
    batt=$(pmset -g batt 2>/dev/null)
    case "$batt" in
        *"'AC Power'"*)      POWER_SOURCE="secteur" ;;
        *"'Battery Power'"*) POWER_SOURCE="batterie" ;;
        *)                   POWER_SOURCE="inconnue" ;;
    esac
    BATT_PCT=$(printf '%s\n' "$batt" | awk 'match($0, /[0-9]+%/) {
        print substr($0, RSTART, RLENGTH - 1); exit }')

    # Un niveau thermique enregistre ? La phrase "No thermal warning level has
    # been recorded" signifie explicitement que non.
    local thermal_seen=0
    case "$out" in
        *"No thermal warning level has been recorded"*) thermal_seen=0 ;;
        *[Tt]hermal*warning*)                          thermal_seen=1 ;;
    esac

    if [ "$SPEED_LIMIT" -ge 100 ]; then
        THROTTLE_CAUSE="aucun"
        return 0
    fi

    if [ "$thermal_seen" = "1" ]; then
        THROTTLE_CAUSE="chaleur"
        return 0
    fi

    if [ "$POWER_SOURCE" = "batterie" ]; then
        THROTTLE_CAUSE="alimentation"
        return 0
    fi

    # Sur secteur et sans alerte thermique, l'alimentation reste la cause la
    # plus probable tant que la batterie est vide ou declaree hors service :
    # brancher le chargeur ne suffit pas a retablir la vitesse, une batterie
    # usee continue de limiter le courant disponible le temps qu'elle remonte.
    collect_battery_health
    case "$BATT_CONDITION" in
        "Service Recommended"|"Replace Soon"|"Replace Now")
            THROTTLE_CAUSE="alimentation"; return 0 ;;
    esac
    if [ -n "$BATT_PCT" ] && [ "$BATT_PCT" -lt 20 ]; then
        THROTTLE_CAUSE="alimentation"
        return 0
    fi

    THROTTLE_CAUSE="inconnue"
}

# Etat de sante de la batterie. system_profiler coute une bonne seconde, donc
# on ne le lit qu'une fois : ni le compte de cycles ni la mention "Service
# Recommended" ne changent pendant une session.
collect_battery_health() {
    [ -n "$BATT_HEALTH_DONE" ] && return 0
    BATT_HEALTH_DONE=1

    local sp
    sp=$(system_profiler SPPowerDataType 2>/dev/null) || return 0
    BATT_CONDITION=$(printf '%s\n' "$sp" | awk -F': ' \
        '/Condition:/ { gsub(/^ +| +$/, "", $2); print $2; exit }')
    BATT_CYCLES=$(printf '%s\n' "$sp" | awk -F': ' \
        '/Cycle Count:/ { gsub(/^ +| +$/, "", $2); print $2+0; exit }')
}

# Temperature du die, ventilateurs et watts : necessite sudo.
# Les formats de powermetrics varient selon les generations de materiel, on
# parse donc de maniere defensive et on affiche "n/d" plutot que d'inventer.
collect_thermal() {
    [ "$HAS_SUDO" = "1" ] || return 0

    local out
    out=$(sudo -n powermetrics --samplers smc,cpu_power -n 1 -i 300 2>/dev/null)
    [ -z "$out" ] && return 0

    local t f w
    t=$(printf '%s\n' "$out" | grep -i 'die temperature' | head -1 \
        | sed -n 's/.*: *\([0-9.]*\).*/\1/p')
    [ -z "$t" ] && t=$(printf '%s\n' "$out" | grep -iE '^CPU die|CPU Thermal' \
        | head -1 | sed -n 's/.*: *\([0-9.]*\).*/\1/p')
    f=$(printf '%s\n' "$out" | grep -iE '^Fan|fan.*rpm' | head -1 \
        | sed -n 's/.*: *\([0-9.]*\).*/\1/p')
    w=$(printf '%s\n' "$out" | grep -iE 'package power|Combined Power' | head -1 \
        | sed -n 's/.*: *\([0-9.]*\).*/\1/p')

    [ -n "$t" ] && TEMP_C="$t"
    [ -n "$f" ] && FAN_RPM="$f"
    [ -n "$w" ] && POWER_W="$w"
}

collect_all() {
    collect_top
    collect_swap
    collect_throttle
    if [ $(( FRAME % THERMAL_EVERY )) -eq 0 ]; then
        collect_thermal
    fi
    FRAME=$(( FRAME + 1 ))
}

# ---------------------------------------------------------------------------
# Diagnostic : traduit les mesures en verdict lisible
# ---------------------------------------------------------------------------

VERDICT=""; VERDICT_COLOR=""; VERDICT_LEVEL=0; DIAG_LINES=""

# Diagnostics : une seule source pour deux consommateurs. DIAG_LINES sert a
# l'affichage terminal, les trois tableaux paralleles servent au mode JSON.
# Les remplir separement les laisserait diverger a la premiere modification.
DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()

# Severite maximale enregistree, tenue par diag_add lui-meme.
#
# Le verdict se derivait d'un accumulateur "severity" mis a jour a la main a
# cote de chaque diag_add. Un seul appel avait ete oublie - "battery_service",
# severite 3 - et le bandeau annoncait donc CORRECT sur une machine dont les
# diagnostics disaient que la batterie ne fournit plus le courant demande. Le
# defaut n'etait pas dans la valeur mais dans le fait qu'elle soit portee deux
# fois : le jour ou l'on ajoute un diagnostic sans penser a l'accumulateur, il
# devient invisible au verdict. Une seule ecriture, donc, dans diag_add.
DIAG_MAX_SEV=0

# Enregistre un diagnostic. Le code est un identifiant stable, insensible a la
# reformulation du message : c'est lui que l'application teste pour declencher
# une alerte. La severite suit l'echelle du verdict, de 0 (correct) a 3
# (surcharge), et eleve le verdict par ce seul chemin.
diag_add() {
    local code="$1" sev="$2" msg="$3"
    DIAG_CODES[${#DIAG_CODES[@]}]="$code"
    DIAG_SEVS[${#DIAG_SEVS[@]}]="$sev"
    DIAG_MSGS[${#DIAG_MSGS[@]}]="$msg"
    DIAG_LINES="${DIAG_LINES}${msg}\n"
    [ "$sev" -gt "$DIAG_MAX_SEV" ] && DIAG_MAX_SEV="$sev"
    return 0
}

analyze() {
    DIAG_LINES=""
    DIAG_CODES=(); DIAG_SEVS=(); DIAG_MSGS=()
    VERDICT_LEVEL=0
    DIAG_MAX_SEV=0
    local severity=0

    if [ "$SPEED_LIMIT" -lt 100 ]; then
        local lost=$(( 100 - SPEED_LIMIT ))
        # La severite d'un diagnostic suit l'echelle du verdict (0 sain,
        # 1 correct, 2 tendu, 3 surcharge). Ces paliers etaient autrefois
        # ecrits deux fois - ici et dans le calcul du verdict - et deux
        # paliers d'un cote contre trois de l'autre laissaient un bridage a
        # 90% annoncer "CORRECT" pendant que ses diagnostics portaient la
        # severite 2. Le verdict se derive desormais de ces severites-ci,
        # elles sont donc la seule echelle.
        local tsev
        if   [ "$SPEED_LIMIT" -le 40 ]; then tsev=3
        elif [ "$SPEED_LIMIT" -le 70 ]; then tsev=2
        else                                 tsev=1
        fi
        diag_add "throttle" "$tsev" "Le CPU est bride a ${SPEED_LIMIT}% de sa vitesse (${lost}% de performance perdue)."

        collect_battery_health
        case "$THROTTLE_CAUSE" in
            chaleur)
                diag_add "throttle_cause_heat" "$tsev" "  Cause : la chaleur (macOS a enregistre une alerte thermique). Verifiez que les grilles ne sont pas obstruees."
                ;;
            alimentation)
                # Le cas trompeur : machine tiede, ventilateurs a fond, et un
                # bridage severe qui n'a rien de thermique.
                local pmsg="  Cause : l'alimentation, pas la chaleur - macOS n'a enregistre aucune alerte thermique."
                if [ "$POWER_SOURCE" = "batterie" ]; then
                    [ -n "$BATT_PCT" ] && pmsg="${pmsg} La machine tourne sur batterie a ${BATT_PCT}%."
                    pmsg="${pmsg} Branchez le chargeur."
                else
                    [ -n "$BATT_PCT" ] && pmsg="${pmsg} Chargeur branche, batterie a ${BATT_PCT}%."
                    # Ne rien promettre ici : sur une batterie usee, recharger
                    # ne leve pas forcement le bridage, et annoncer un retour a
                    # la normale qui ne vient pas ferait douter du reste.
                    pmsg="${pmsg} Le bridage peut persister le temps que la batterie remonte, ou tant qu'elle n'est pas remplacee."
                fi
                diag_add "throttle_cause_power" "$tsev" "$pmsg"
                if [ "$BATT_CONDITION" = "Service Recommended" ] || \
                   [ "$BATT_CONDITION" = "Replace Soon" ] || \
                   [ "$BATT_CONDITION" = "Replace Now" ]; then
                    # BATT_CYCLES peut rester vide (lecture system_profiler
                    # impossible) alors que BATT_CONDITION, lui, est connu.
                    # Composer la phrase sans jamais interpoler un champ vide :
                    # "apres  cycles" (double espace, nombre absent) serait une
                    # phrase cassee, pas seulement une donnee manquante.
                    local cycles_clause
                    if [ -n "$BATT_CYCLES" ]; then
                        cycles_clause=" apres ${BATT_CYCLES} cycles"
                    else
                        cycles_clause=" (nombre de cycles indisponible)"
                    fi
                    diag_add "battery_service" 3 "  Batterie declaree \"${BATT_CONDITION}\" par macOS${cycles_clause} : elle ne fournit plus le courant demande, le bridage persistera sur batterie."
                fi
                ;;
            inconnue)
                diag_add "throttle_cause_unknown" "$tsev" "  Cause indeterminee : aucune alerte thermique enregistree alors que la machine est sur secteur."
                ;;
        esac
    fi

    if [ "$SWAP_USED_MB" -gt 1024 ]; then
        diag_add "swap_critical" 3 "$(fmt_mb $SWAP_USED_MB) de swap actif : la RAM est saturee, le disque compense et tout ralentit."
    elif [ "$SWAP_USED_MB" -gt 128 ]; then
        diag_add "swap_pressure" 2 "$(fmt_mb $SWAP_USED_MB) de swap utilise : la memoire commence a manquer."
    fi

    if [ "$MEM_PCT" -ge 90 ]; then
        diag_add "mem_critical" 3 "Memoire a ${MEM_PCT}% : plus de marge disponible."
    elif [ "$MEM_PCT" -ge 80 ]; then
        # Sans ce diag_add, ce palier montait "severity" a 1 sans rien
        # inscrire : le document sortait un verdict CORRECT avec
        # "diagnostics": [], c'est-a-dire un etat non vert que rien
        # n'expliquait. Toute elevation de severite doit laisser une trace
        # nommee, sinon l'application ne peut ni l'afficher ni la tester.
        diag_add "mem_pressure" 1 "Memoire a ${MEM_PCT}% : la marge se reduit."
    fi

    if [ "$LOAD_PCT" -ge 200 ]; then
        diag_add "load_saturated" 3 "Charge moyenne ${LOAD1} pour ${NCPU} threads ($(load_trend)) : la file d'attente est saturee."
    elif [ "$LOAD_PCT" -ge 100 ]; then
        diag_add "load_max" 2 "Charge moyenne ${LOAD1} pour ${NCPU} threads ($(load_trend)) : la machine est au maximum."
    fi

    # Temps noyau qui ecrase le temps utilisateur : la machine s'occupe d'
    # elle-meme au lieu de travailler. Les coupables ne sont alors pas dans le
    # tableau, qui classe par CPU consomme : un processus qui meurt et renait
    # toutes les cinq secondes n'accumule aucun temps mais fait payer au noyau
    # un fork, un exec et un rapport de crash a chaque tour. La liste des
    # relances (launchctl) et les rapports de crash recents parlent davantage.
    local sys_dominates
    sys_dominates=$(awk -v u="$CPU_USER" -v s="$CPU_SYS" \
        'BEGIN { print (s > 40 && s > u * 2) ? 1 : 0 }')
    if [ "$sys_dominates" = "1" ]; then
        diag_add "sys_dominant" 2 "Temps noyau ${CPU_SYS}% contre ${CPU_USER}% utilisateur : la machine se debat au lieu de travailler. Cherchez une boucle de redemarrage plutot qu'un gros processus :\n  ls -t ~/Library/Logs/DiagnosticReports | head"
    fi

    local nguilty; nguilty=$(count_guilty)
    if [ "$nguilty" -gt 0 ]; then
        diag_add "guilty_procs" 2 "${nguilty} processus depasse(nt) les seuils de surcharge (marques ! ci-dessous)."
    fi

    # Le verdict est la severite maximale des diagnostics emis, sans autre
    # source. Un diagnostic ne peut donc plus exister sans peser sur le
    # bandeau, et un bandeau ne peut plus s'elever sans qu'un diagnostic le
    # nomme : les deux moities du meme fait ne peuvent plus diverger.
    severity=$DIAG_MAX_SEV

    # VERDICT_LEVEL suit la meme source que le libelle affiche : severity.
    # Deriver le niveau JSON en relisant VERDICT (destine a l'affichage)
    # romprait des que ce libelle serait retouche pour l'interface.
    VERDICT_LEVEL=$severity

    case $severity in
        # "Rien a signaler" passe par diag_add comme n'importe quel autre
        # diagnostic : ecrire directement dans DIAG_LINES le rendait visible
        # au terminal et invisible au document JSON, qui emettait alors un
        # tableau vide. DIAG_LINES est vide a ce point (severity 0 signifie
        # qu'aucun diag_add n'a eu lieu), donc le texte affiche est
        # rigoureusement le meme qu'avant : une ligne suivie d'un "\n".
        0) VERDICT="SAIN";     VERDICT_COLOR="$C_BGRN"
           diag_add "all_clear" 0 "Rien a signaler : ressources et thermique dans le vert." ;;
        1) VERDICT="CORRECT";  VERDICT_COLOR="$C_GRN" ;;
        2) VERDICT="TENDU";    VERDICT_COLOR="$C_YLW" ;;
        3) VERDICT="SURCHARGE"; VERDICT_COLOR="$C_BRED" ;;
    esac
}

is_guilty() {  # is_guilty <score> <cpu> <memMB>
    awk -v s="$1" -v c="$2" -v m="$3" \
        -v ts="$THRESH_SCORE" -v tc="$THRESH_CPU" -v tm="$THRESH_MEM_MB" \
        'BEGIN { exit !(s >= ts || c >= tc || m >= tm) }'
}

# PROC_FILE a trois lecteurs - count_guilty, render_procs et emit_json - et
# tous trois doivent lire les memes lignes. La garde "|| [ -n ... ]" couvre la
# derniere ligne quand elle n'est pas terminee par un saut de ligne : sans
# elle, "read" y echoue silencieusement et le corps de la boucle ne s'execute
# jamais pour cette ligne. Ne la poser que dans emit_json faisait diverger les
# lecteurs : un unique processus coupable en derniere ligne etait annonce
# "guilty": true dans "procs", mais count_guilty le comptait pour zero, donc
# ni le diagnostic "guilty_procs" ni le niveau de verdict ne le voyaient.
# La condition ne se declenche que si "read" a effectivement rempli au moins
# une variable ; sur un fichier vide ou en fin de flux reelle, tous les champs
# restent vides et la boucle s'arrete normalement.
count_guilty() {
    local n=0 score pid cpu mem pow name
    while IFS=$(printf '\t') read -r score pid cpu mem pow name \
        || [ -n "$score$pid$cpu$mem$pow$name" ]; do
        [ -z "$pid" ] && continue
        if is_guilty "$score" "$cpu" "$mem"; then n=$(( n + 1 )); fi
    done < "$PROC_FILE"
    printf '%s' "$n"
}

# ---------------------------------------------------------------------------
# Rendu
# ---------------------------------------------------------------------------

render_header() {
    local w; w=$(term_width)
    printf '%s%s MONITOR MAC %s%s  %s  %s coeurs  %s Go  macOS %s%s\n' \
        "$C_BOLD" "$C_CYN" "$C_RESET" "$C_DIM" \
        "$(date '+%H:%M:%S')" "$NCPU" "$(( MEM_TOTAL_MB / 1024 ))" "$OSVER" "$C_RESET"
}

render_gauges() {
    local w bw
    w=$(term_width)
    bw=$(( w - 46 ))
    [ "$bw" -lt 10 ] && bw=10
    [ "$bw" -gt 40 ] && bw=40

    # CPU : segment clair = temps utilisateur, segment magenta = temps noyau.
    printf ' %sCPU %s ' "$C_BOLD" "$C_RESET"
    bar_cpu "$CPU_USER" "$CPU_SYS" "$bw"
    printf ' %s%5.1f%%%s  %susr %s%s / %ssys %s%s\n' \
        "$(color_pct "$CPU_BUSY")" "$CPU_BUSY" "$C_RESET" \
        "$C_DIM" "$CPU_USER" "$C_RESET" \
        "$C_MAG" "$CPU_SYS" "$C_RESET"

    # Charge : au-dela de 100% la barre est pleine quoi qu'il arrive, donc elle
    # cesse d'informer. Le remplissage passe alors de "|" a "=" pour signaler le
    # depassement, et les trois moyennes remplacent le nombre unique - c'est
    # leur pente qui dit si la situation se resorbe.
    local load_ch='|'
    [ "$LOAD_PCT" -gt 100 ] && load_ch='='
    printf ' %sLOAD%s ' "$C_BOLD" "$C_RESET"
    bar "$LOAD_PCT" "$bw" "$load_ch"
    printf ' %s%5s%%%s  %s%.1f/%.1f/%.1f  %s%s\n' \
        "$(color_pct "$LOAD_PCT")" "$LOAD_PCT" "$C_RESET" \
        "$C_DIM" "$LOAD1" "$LOAD5" "$LOAD15" "$(load_trend)" "$C_RESET"

    # Memoire
    printf ' %sRAM %s ' "$C_BOLD" "$C_RESET"
    bar "$MEM_PCT" "$bw"
    printf ' %s%5s%%%s  %s%s / %s  wired %s%s\n' \
        "$(color_pct "$MEM_PCT")" "$MEM_PCT" "$C_RESET" \
        "$C_DIM" "$(fmt_mb $MEM_USED_MB)" "$(fmt_mb $MEM_TOTAL_MB)" \
        "$(fmt_mb $MEM_WIRED_MB)" "$C_RESET"

    # Swap
    local swap_pct=0
    [ "$SWAP_TOTAL_MB" -gt 0 ] && swap_pct=$(( SWAP_USED_MB * 100 / SWAP_TOTAL_MB ))
    printf ' %sSWAP%s ' "$C_BOLD" "$C_RESET"
    bar "$swap_pct" "$bw"
    printf ' %s%5s%%%s  %s%s utilise  compresse %s%s\n' \
        "$(color_pct "$swap_pct")" "$swap_pct" "$C_RESET" \
        "$C_DIM" "$(fmt_mb $SWAP_USED_MB)" "$(fmt_mb $MEM_COMP_MB)" "$C_RESET"

    # Thermique : le brindage est inverse (100 = pas de bridage = bon)
    local therm_pct=$(( 100 - SPEED_LIMIT ))
    printf ' %sTHRM%s ' "$C_BOLD" "$C_RESET"
    bar "$therm_pct" "$bw"
    printf ' %s%5s%%%s  %s' \
        "$(color_pct "$therm_pct")" "$therm_pct" "$C_RESET" "$C_DIM"
    printf 'bridage %s' "$THERM_LEVEL"
    # La cause compte autant que le niveau : "critique" sur une machine tiede
    # envoie nettoyer des ventilateurs qui n'y sont pour rien.
    case "$THROTTLE_CAUSE" in
        chaleur|alimentation|inconnue) printf ' (%s)' "$THROTTLE_CAUSE" ;;
    esac
    [ -n "$TEMP_C" ]  && printf '  %s C' "$TEMP_C"
    [ -n "$FAN_RPM" ] && printf '  %s rpm' "$FAN_RPM"
    [ -n "$POWER_W" ] && printf '  %s W' "$POWER_W"
    printf '%s\n' "$C_RESET"
}

render_procs() {
    local w; w=$(term_width)
    local namew=$(( w - 45 ))
    [ "$namew" -lt 12 ] && namew=12
    [ "$namew" -gt 34 ] && namew=34

    printf '%s  %-2s %-7s %-*s %8s %8s %7s %6s%s\n' \
        "$C_BOLD$C_DIM" "#" "PID" "$namew" "PROCESSUS" \
        "CPU%" "MEM" "ENERGIE" "SCORE" "$C_RESET"

    local i=1 score pid cpu mem pow name flag col shortname
    # Meme garde de derniere ligne que count_guilty et emit_json : voir le
    # commentaire de count_guilty.
    while IFS=$(printf '\t') read -r score pid cpu mem pow name \
        || [ -n "$score$pid$cpu$mem$pow$name" ]; do
        [ -z "$pid" ] && continue

        # Les deux marqueurs se cumulent : un processus protege peut tres bien
        # etre celui qui surcharge la machine (WindowServer sous forte charge
        # graphique). Ecraser "!" par "P" faisait mentir le verdict, qui compte
        # les coupables sans distinguer les proteges : il annoncait N processus
        # marques "!" et le tableau en montrait moins.
        if is_guilty "$score" "$cpu" "$mem"; then
            flag="!"; col="$C_BRED"
        else
            flag=""; col=""
        fi

        if is_protected "$name" "$pid"; then
            flag="P$flag"
            [ -z "$col" ] && col="$C_DIM"
        fi

        shortname=$(printf '%.*s' "$namew" "$name")

        printf '%s%-2s%-2s %-7s %-*s %8s %8s %7s %6s%s\n' \
            "$col" "$flag" "$i" "$pid" "$namew" "$shortname" \
            "$cpu" "$(fmt_mb "$mem")" "$pow" "$score" "$C_RESET"

        i=$(( i + 1 ))
    done < "$PROC_FILE"
}

render_verdict() {
    printf ' %sETAT : %s%s%s' "$C_BOLD" "$VERDICT_COLOR" "$VERDICT" "$C_RESET"
    printf '   %stri : %s%s\n' "$C_DIM" "$SORT_KEY" "$C_RESET"
    # %b interprete les \n de DIAG_LINES ; l'indentation vient apres, sinon
    # sed ne verrait qu'une seule ligne.
    printf '%b' "$DIAG_LINES" | sed 's/^/   /'
}

# Emet un nombre, ou null si la valeur est vide OU n'a pas la forme d'un
# nombre. Un capteur indisponible n'est pas un capteur qui mesure zero : la
# difference doit survivre au transport.
#
# La validation de forme n'est pas cosmetique : "$PROC_FILE" est lu par
# "IFS=<tab> read -r score pid cpu mem pow name", et IFS ne contenant qu'un
# seul caractere de separation, bash fusionne les tabulations consecutives
# comme des blancs. Un champ vide avant le dernier (ex : score absent) decale
# donc toutes les colonnes suivantes d'une position, et un nom de processus
# peut se retrouver lu comme la valeur de "power". Emis brut, ce texte
# produirait un JSON non quotable ni decodable ("power": procD au lieu d'une
# chaine ou d'un nombre). Verifier ici, a la sortie de chaque champ numerique
# du document (host, cpu, load, mem, swap, battery, sensors, procs), referme
# le probleme a sa racine plutot que de corriger chaque lecteur en amont.
#
# awk plutot qu'un motif "case" : le format attendu (signe optionnel, entiers
# et decimaux) se lit d'un coup dans une expression reguliere, alors que les
# motifs glob de "case" ne peuvent pas exprimer "au moins un chiffre" sans
# s'enumerer chiffre par chiffre.
json_num_or_null() {
    awk -v v="${1:-}" 'BEGIN {
        if (v ~ /^[+-]?[0-9]+(\.[0-9]+)?$/) { printf "%s", v; exit }
        printf "null"
    }'
}

# Variante entiere, pour les champs qu'un decodeur type lit comme un entier.
# "pid" en est le seul cas : il vient de PROC_FILE, sujet au decalage de
# colonnes decrit ci-dessus, et le laisser brut a deux issues distinctes.
# Du texte non quote ("pid": procD) casse le document entier ; plus
# sournoisement, "pid": 1.0 est du JSON parfaitement valide qu'un "Int" Swift
# refuse - et JSONDecoder abandonne alors tout le document, pas seulement ce
# champ. On tronque donc vers l'entier plutot que d'emettre une forme
# decimale, et on retombe sur null quand la valeur n'a pas la forme d'un
# nombre du tout.
json_int_or_null() {
    awk -v v="${1:-}" 'BEGIN {
        if (v ~ /^[+-]?[0-9]+$/)             { printf "%d", v; exit }
        if (v ~ /^[+-]?[0-9]+\.[0-9]+$/)     { printf "%d", int(v); exit }
        printf "null"
    }'
}

# Emet une chaine JSON quotee, ou null si la valeur est absente. Une lecture
# ratee vaut null, comme pour les nombres : "" est une chaine mesuree vide,
# null est une absence de mesure, et la difference doit survivre au
# transport. Reserve aux champs qui peuvent legitimement manquer
# (throttle.battery.condition) : les champs a valeurs fermees de la
# conception restent des chaines toujours presentes, sinon leur "enum" Swift
# devrait devenir optionnel sans qu'aucune lecture ne le justifie.
json_str_or_null() {
    if [ -z "${1:-}" ]; then
        printf 'null'
    else
        printf '"%s"' "$(json_escape "$1")"
    fi
}

# Disponibilite des capteurs : un seul fait, deux lecteurs (le self-test et
# emit_json). powermetrics parse trois mesures independantes dont les formats
# varient selon le materiel ; une machine qui expose le regime ventilateur
# sans la temperature tient de vraies mesures. Deriver la disponibilite de la
# seule temperature faisait annoncer "available": false a cote d'un fan_rpm
# renseigne, et l'application aurait invite a "activer les capteurs" qu'elle
# lisait deja.
sensors_available() {
    [ -n "${TEMP_C:-}" ] || [ -n "${FAN_RPM:-}" ] || [ -n "${POWER_W:-}" ]
}

# Emet l'etat complet en JSON sur stdout.
#
# Aucune couleur, aucune sequence ANSI : ce flux est destine a un programme,
# pas a un terminal. Les nombres sont emis sans guillemets, les chaines avec ;
# les valeurs absentes deviennent null plutot que zero, pour qu'un capteur
# indisponible ne se confonde pas avec un capteur qui mesure zero.
emit_json() {
    printf '{\n'
    printf '  "version": 1,\n'
    # "date +%z" rend "+0200" ; RFC 3339 - et la conception - veulent
    # "+02:00". Les decodeurs Swift tolerent les deux, un parseur strict
    # refuse le premier. On reinsere le deux-points avec awk : le sed de
    # macOS conviendrait ici (pas de sequence d'echappement en jeu) mais awk
    # garde le script sur un seul outil de texte pour ce genre de retouche.
    printf '  "timestamp": "%s",\n' \
        "$(date +%Y-%m-%dT%H:%M:%S%z \
           | awk '{ n = length($0); printf "%s:%s", substr($0, 1, n - 2), substr($0, n - 1) }')"

    printf '  "host": { "ncpu": %s, "mem_total_mb": %s, "os": "%s", "arch": "%s" },\n' \
        "$(json_num_or_null "$NCPU")" "$(json_num_or_null "$MEM_TOTAL_MB")" \
        "$(json_escape "$OSVER")" "$(json_escape "$ARCH")"

    printf '  "cpu": { "busy": %s, "usr": %s, "sys": %s, "idle": %s },\n' \
        "$(json_num_or_null "$CPU_BUSY")" "$(json_num_or_null "$CPU_USER")" \
        "$(json_num_or_null "$CPU_SYS")" "$(json_num_or_null "$CPU_IDLE")"

    printf '  "load": { "m1": %s, "m5": %s, "m15": %s, "pct": %s, "trend": "%s" },\n' \
        "$(json_num_or_null "$LOAD1")" "$(json_num_or_null "$LOAD5")" \
        "$(json_num_or_null "$LOAD15")" "$(json_num_or_null "$LOAD_PCT")" \
        "$(json_escape "$(load_trend)")"

    printf '  "mem": { "used_mb": %s, "total_mb": %s, "wired_mb": %s, "compressed_mb": %s, "pct": %s },\n' \
        "$(json_num_or_null "$MEM_USED_MB")" "$(json_num_or_null "$MEM_TOTAL_MB")" \
        "$(json_num_or_null "$MEM_WIRED_MB")" "$(json_num_or_null "$MEM_COMP_MB")" \
        "$(json_num_or_null "$MEM_PCT")"

    local swap_pct=0
    [ "$SWAP_TOTAL_MB" -gt 0 ] && swap_pct=$(( SWAP_USED_MB * 100 / SWAP_TOTAL_MB ))
    printf '  "swap": { "used_mb": %s, "total_mb": %s, "pct": %s },\n' \
        "$(json_num_or_null "$SWAP_USED_MB")" "$(json_num_or_null "$SWAP_TOTAL_MB")" \
        "$(json_num_or_null "$swap_pct")"

    printf '  "throttle": {\n'
    printf '    "speed_limit": %s,\n'   "$(json_num_or_null "$SPEED_LIMIT")"
    printf '    "level": "%s",\n'       "$(json_escape "$THERM_LEVEL")"
    printf '    "cause": "%s",\n'       "$(json_escape "$THROTTLE_CAUSE")"
    printf '    "power_source": "%s",\n' "$(json_escape "$POWER_SOURCE")"
    # "condition" passe par json_str_or_null : une lecture system_profiler
    # ratee laissait "" la ou "cycles" - meme lecture, meme echec - valait
    # deja null. Deux representations de la meme absence obligeaient
    # l'application a tester les deux formes.
    printf '    "battery": { "pct": %s, "condition": %s, "cycles": %s }\n' \
        "$(json_num_or_null "$BATT_PCT")" \
        "$(json_str_or_null "$BATT_CONDITION")" \
        "$(json_num_or_null "$BATT_CYCLES")"
    printf '  },\n'

    local sensors_ok="false"
    sensors_available && sensors_ok="true"
    printf '  "sensors": { "temp_c": %s, "fan_rpm": %s, "power_w": %s, "available": %s },\n' \
        "$(json_num_or_null "$TEMP_C")" \
        "$(json_num_or_null "$FAN_RPM")" \
        "$(json_num_or_null "$POWER_W")" \
        "$sensors_ok"

    printf '  "verdict": { "level": %s, "label": "%s" },\n' \
        "$(json_num_or_null "$VERDICT_LEVEL")" "$(json_escape "$VERDICT")"

    printf '  "procs": [\n'
    local first=1 score pid cpu mem pow name guilty protected
    # Garde de derniere ligne : voir le commentaire de count_guilty, qui la
    # porte desormais aussi, comme render_procs.
    while IFS=$(printf '\t') read -r score pid cpu mem pow name \
        || [ -n "$score$pid$cpu$mem$pow$name" ]; do
        [ -z "$pid" ] && continue
        [ "$first" -eq 0 ] && printf ',\n'
        first=0
        if is_guilty "$score" "$cpu" "$mem"; then guilty="true"; else guilty="false"; fi
        if is_protected "$name" "$pid"; then protected="true"; else protected="false"; fi
        printf '    { "pid": %s, "name": "%s", "cpu": %s, "mem_mb": %s, "power": %s, "score": %s, "guilty": %s, "protected": %s }' \
            "$(json_int_or_null "$pid")" "$(json_escape "$name")" \
            "$(json_num_or_null "$cpu")" "$(json_num_or_null "$mem")" \
            "$(json_num_or_null "$pow")" "$(json_num_or_null "$score")" \
            "$guilty" "$protected"
    done < "$PROC_FILE"
    [ "$first" -eq 0 ] && printf '\n'
    printf '  ],\n'

    printf '  "diagnostics": [\n'
    local i=0 n=${#DIAG_CODES[@]} msg
    while [ "$i" -lt "$n" ]; do
        [ "$i" -gt 0 ] && printf ',\n'
        # DIAG_MSGS stocke un "\n" litteral (antislash suivi de la lettre n) :
        # ce tableau alimente aussi DIAG_LINES, destine a "printf '%b'" pour
        # l'affichage terminal. json_escape echapperait cet antislash tel
        # quel et produirait la sequence JSON "\\n" (antislash, n) plutot que
        # "\n" (saut de ligne) : le decodeur rendrait alors un antislash
        # visible au lieu de couper la ligne. On convertit donc la sequence
        # litterale en vrai saut de ligne avant l'echappement.
        #
        # La substitution bash ${..//motif/remplacement} est preferee a
        # "printf '%b'" : elle ne touche que cette sequence precise, alors que
        # printf '%b' interpreterait aussi \t, \\, \a, les echappements
        # octaux, etc. si un message venait un jour a en contenir - un risque
        # que la substitution litterale n'a pas.
        msg="${DIAG_MSGS[$i]//\\n/$'\n'}"
        printf '    { "code": "%s", "severity": %s, "message": "%s" }' \
            "$(json_escape "${DIAG_CODES[$i]}")" \
            "$(json_num_or_null "${DIAG_SEVS[$i]}")" \
            "$(json_escape "$msg")"
        i=$(( i + 1 ))
    done
    [ "$n" -gt 0 ] && printf '\n'
    printf '  ]\n'

    printf '}\n'
}

# Mode --json : collecte, analyse, emission, puis on rend la main.
#
# collect_battery_health() est appelee inconditionnellement, alors que
# collect_throttle() et analyze() ne l'appellent que depuis leurs branches de
# bridage. Sur une machine saine (speed_limit a 100) le document sortait
# sinon "battery": { "pct": 34, "condition": null, "cycles": null }, et la
# regle d'alerte "battery_service" de la conception ne pouvait
# structurellement se declencher qu'une fois le processeur deja bride : une
# alerte censee prevenir arrivait apres le symptome. Le cout - une seconde de
# system_profiler - est acceptable pour une emission unique, et
# BATT_HEALTH_DONE garantit un seul appel.
run_json() {
    collect_all
    collect_battery_health
    analyze
    emit_json
}

render_footer() {
    printf '%s [k] arreter un processus   [p] liberer la RAM   [s] changer le tri   [r] rafraichir   [q] quitter%s\n' \
        "$C_DIM" "$C_RESET"
}

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

# Retrouve le nom d'un PID dans la liste affichee
proc_name_of() {
    awk -F"$(printf '\t')" -v p="$1" '$2 == p { print $6; exit }' "$PROC_FILE"
}

do_kill() {
    tput cnorm >&2 2>/dev/null
    printf '\n%sNumero de ligne ou PID a arreter (vide = annuler) : %s' "$C_BOLD" "$C_RESET"
    local answer; read -r answer
    [ -z "$answer" ] && return 0

    case "$answer" in
        ''|*[!0-9]*) printf '%sEntree invalide.%s\n' "$C_RED" "$C_RESET"; sleep 1.5; return 0 ;;
    esac

    # Un nombre <= TOP_N est interprete comme un numero de ligne
    local pid name
    if [ "$answer" -le "$TOP_N" ]; then
        local line; line=$(sed -n "${answer}p" "$PROC_FILE")
        if [ -z "$line" ]; then
            printf '%sLigne %s inexistante.%s\n' "$C_RED" "$answer" "$C_RESET"; sleep 1.5; return 0
        fi
        pid=$(printf '%s' "$line" | cut -f2)
        name=$(printf '%s' "$line" | cut -f6)
    else
        pid="$answer"
        name=$(proc_name_of "$pid")
        [ -z "$name" ] && name=$(ps -p "$pid" -o comm= 2>/dev/null | sed 's|.*/||')
    fi

    if [ -z "$name" ] || ! kill -0 "$pid" 2>/dev/null; then
        printf '%sPID %s introuvable ou deja termine.%s\n' "$C_RED" "$pid" "$C_RESET"
        sleep 1.5; return 0
    fi

    if is_protected "$name" "$pid"; then
        printf '\n%sREFUS : "%s" (PID %s) est un processus systeme protege.%s\n' \
            "$C_BRED" "$name" "$pid" "$C_RESET"
        printf '%sL'"'"'arreter deconnecterait ta session ou ferait paniquer le noyau.%s\n' \
            "$C_DIM" "$C_RESET"
        printf 'Appuie sur Entree pour continuer.'; read -r _
        return 0
    fi

    printf '\n%sArreter "%s" (PID %s) ?%s\n' "$C_BOLD" "$name" "$pid" "$C_RESET"
    printf '%sLes donnees non enregistrees de cette application seront perdues.%s\n' \
        "$C_DIM" "$C_RESET"
    printf 'Tape %soui%s pour confirmer : ' "$C_BOLD" "$C_RESET"
    local confirm; read -r confirm

    if [ "$confirm" != "oui" ] && [ "$confirm" != "o" ]; then
        printf '%sAnnule.%s\n' "$C_DIM" "$C_RESET"; sleep 1; return 0
    fi

    if kill -9 "$pid" 2>/dev/null; then
        printf '%s"%s" (PID %s) arrete.%s\n' "$C_BGRN" "$name" "$pid" "$C_RESET"
    elif [ "$HAS_SUDO" = "1" ] && sudo -n kill -9 "$pid" 2>/dev/null; then
        printf '%s"%s" (PID %s) arrete via sudo.%s\n' "$C_BGRN" "$name" "$pid" "$C_RESET"
    else
        printf '%sEchec : impossible d'"'"'arreter le PID %s.%s\n' "$C_RED" "$pid" "$C_RESET"
    fi
    sleep 1.5
}

do_purge() {
    tput cnorm >&2 2>/dev/null
    printf '\n%sLiberer la memoire inactive (purge) ? [o/N] : %s' "$C_BOLD" "$C_RESET"
    local confirm; read -r confirm
    case "$confirm" in
        o|O|oui|y|Y) ;;
        *) return 0 ;;
    esac

    local before="$MEM_USED_MB"
    printf '%sPurge en cours (quelques secondes)...%s\n' "$C_DIM" "$C_RESET"
    if sudo -n purge 2>/dev/null || sudo purge 2>/dev/null; then
        collect_top
        local freed=$(( before - MEM_USED_MB ))
        if [ "$freed" -gt 0 ]; then
            printf '%s%s liberes.%s\n' "$C_BGRN" "$(fmt_mb $freed)" "$C_RESET"
        else
            printf '%sPurge effectuee, aucune memoire inactive a recuperer.%s\n' \
                "$C_DIM" "$C_RESET"
        fi
    else
        printf '%sEchec de la purge (sudo requis).%s\n' "$C_RED" "$C_RESET"
    fi
    sleep 2
}

cycle_sort() {
    case "$SORT_KEY" in
        score) SORT_KEY="cpu" ;;
        cpu)   SORT_KEY="mem" ;;
        mem)   SORT_KEY="power" ;;
        *)     SORT_KEY="score" ;;
    esac
}

# ---------------------------------------------------------------------------
# Mode TUI
# ---------------------------------------------------------------------------

run_tui() {
    # Masquer le curseur et le restaurer sont les deux moities d'une meme
    # operation, et elles doivent sortir sur le meme flux. cleanup() envoie
    # "cnorm" sur stderr ; emettre "civis" sur stdout laissait
    # "./monitor_mac.sh 2>/dev/null" masquer le curseur sans jamais le rendre,
    # et le terminal restait aveugle apres la sortie. Tous les civis/cnorm du
    # script vont donc sur stderr.
    #
    # Le positionnement de curseur du redessin ("\033[2J", "\033[H",
    # "\033[J") reste sur stdout : il est indissociable du rendu, dont chaque
    # ligne porte deja EOL ("\033[K") au milieu du texte. Le deplacer casserait
    # l'affichage temps reel des que stderr et stdout divergent, alors que la
    # visibilite du curseur, elle, est un etat de terminal a rendre en sortant.
    tput civis >&2 2>/dev/null
    printf '\033[2J'

    while :; do
        collect_all
        analyze

        # Curseur en haut a gauche ; chaque ligne efface sa fin pour eviter le
        # scintillement d'un clear complet.
        #
        # Surtout pas sed ici : le sed de macOS n'interprete pas "\033" dans un
        # remplacement, il jette le backslash et ecrit les caracteres "033[K" en
        # clair au bout de chaque ligne. On construit la sequence une fois avec
        # printf (qui, lui, comprend \033) et on la recopie telle quelle.
        printf '\033[H'
        {
            render_header
            hr; printf '\n'
            render_gauges
            hr; printf '\n'
            render_procs
            hr; printf '\n'
            render_verdict
            hr; printf '\n'
            render_footer
        } | while IFS= read -r line; do
            printf '%s%s\n' "$line" "$EOL"
        done
        printf '\033[J'

        local key=""
        read -r -s -n 1 -t "$INTERVAL" key 2>/dev/null || true

        case "$key" in
            q|Q) break ;;
            k|K) tput cnorm >&2 2>/dev/null; do_kill; tput civis >&2 2>/dev/null; printf '\033[2J' ;;
            p|P) tput cnorm >&2 2>/dev/null; do_purge; tput civis >&2 2>/dev/null; printf '\033[2J' ;;
            s|S) cycle_sort ;;
            r|R) ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Mode rapport
# ---------------------------------------------------------------------------

run_report() {
    collect_all
    analyze

    printf '\n'
    render_header
    hr; printf '\n'
    render_gauges
    hr; printf '\n'
    render_procs
    hr; printf '\n'
    render_verdict
    hr; printf '\n'

    local nguilty; nguilty=$(count_guilty)

    if [ "$nguilty" -eq 0 ]; then
        case "$VERDICT" in
            SAIN|CORRECT)
                printf '\n%sAucun processus ne depasse les seuils de surcharge.%s\n\n' \
                    "$C_GRN" "$C_RESET"
                return 0 ;;
            *)
                # La machine souffre sans qu'un seul processus soit fautif :
                # c'est le cumul qui sature. On propose quand meme d'agir sur
                # les plus gros contributeurs.
                printf '\n%sAucun processus n'"'"'est fautif a lui seul : c'"'"'est leur cumul qui sature\n' "$C_YLW"
                printf 'la machine. Arreter les premiers de la liste soulagera quand meme.%s\n' "$C_RESET" ;;
        esac
    fi

    if [ ! -t 0 ]; then
        printf '\n%sMode non interactif : aucune action proposee.%s\n\n' "$C_DIM" "$C_RESET"
        return 0
    fi

    printf '\n%sProcessus a arreter : numeros separes par des espaces, ou "aucun".%s\n' \
        "$C_BOLD" "$C_RESET"
    printf '> '
    local answer; read -r answer
    [ -z "$answer" ] && return 0
    case "$answer" in
        aucun|non|n|N) return 0 ;;
    esac

    local n
    for n in $answer; do
        case "$n" in
            ''|*[!0-9]*) printf '%s"%s" ignore (pas un numero).%s\n' "$C_DIM" "$n" "$C_RESET"; continue ;;
        esac
        local line; line=$(sed -n "${n}p" "$PROC_FILE")
        [ -z "$line" ] && { printf '%sLigne %s inexistante.%s\n' "$C_DIM" "$n" "$C_RESET"; continue; }

        local pid name
        pid=$(printf '%s' "$line" | cut -f2)
        name=$(printf '%s' "$line" | cut -f6)

        if is_protected "$name" "$pid"; then
            printf '%sREFUS : "%s" (PID %s) est protege.%s\n' "$C_BRED" "$name" "$pid" "$C_RESET"
            continue
        fi

        printf 'Arreter "%s" (PID %s) ? Tape %soui%s : ' "$name" "$pid" "$C_BOLD" "$C_RESET"
        local confirm; read -r confirm
        if [ "$confirm" != "oui" ] && [ "$confirm" != "o" ]; then
            printf '%s  annule.%s\n' "$C_DIM" "$C_RESET"; continue
        fi

        if kill -9 "$pid" 2>/dev/null || sudo -n kill -9 "$pid" 2>/dev/null; then
            printf '%s  "%s" arrete.%s\n' "$C_BGRN" "$name" "$C_RESET"
        else
            printf '%s  echec sur le PID %s.%s\n' "$C_RED" "$pid" "$C_RESET"
        fi
    done
    printf '\n'
}

# ---------------------------------------------------------------------------
# Auto-test : verifie que chaque parseur renvoie une valeur exploitable.
# Les formats de top / vm_stat / pmset changent avec les versions de macOS,
# ce test dit tout de suite lequel a casse.
# ---------------------------------------------------------------------------

TESTS_OK=0; TESTS_KO=0

check() {  # check <libelle> <valeur> <condition awk sur v>
    local label="$1" value="$2" cond="$3"
    if [ -n "$value" ] && awk -v v="$value" "BEGIN { exit !($cond) }" 2>/dev/null; then
        printf '  %sOK  %s%s = %s\n' "$C_GRN" "$C_RESET" "$label" "$value"
        TESTS_OK=$(( TESTS_OK + 1 ))
    else
        printf '  %sKO  %s%s = "%s"  (attendu : %s)\n' \
            "$C_RED" "$C_RESET" "$label" "$value" "$cond"
        TESTS_KO=$(( TESTS_KO + 1 ))
    fi
}

run_selftest() {
    printf '\n%sAuto-test des parseurs%s  (%s, macOS %s, %s)\n\n' \
        "$C_BOLD" "$C_RESET" "$CPU_BRAND" "$OSVER" "$ARCH"

    printf '%sSysteme%s\n' "$C_BOLD" "$C_RESET"
    check "hw.logicalcpu"   "$NCPU"         "v >= 1"
    check "hw.memsize (Mo)" "$MEM_TOTAL_MB" "v >= 512"

    printf '\n%sCollecte top%s\n' "$C_BOLD" "$C_RESET"
    collect_top
    check "CPU occupe %"    "$CPU_BUSY"     "v >= 0 && v <= 100"
    check "CPU user %"      "$CPU_USER"     "v >= 0 && v <= 100"
    check "charge 1 min"    "$LOAD1"        "v >= 0"
    check "charge 5 min"    "$LOAD5"        "v >= 0"
    check "charge 15 min"   "$LOAD15"       "v >= 0"
    check "memoire utilisee (Mo)" "$MEM_USED_MB" "v > 0 && v <= $MEM_TOTAL_MB"
    check "memoire wired (Mo)"    "$MEM_WIRED_MB" "v > 0"
    check "memoire %"       "$MEM_PCT"      "v >= 0 && v <= 100"

    local nproc; nproc=$(wc -l < "$PROC_FILE" | tr -d ' ')
    check "processus collectes" "$nproc" "v >= 3"

    printf '\n%sSwap et thermique%s\n' "$C_BOLD" "$C_RESET"
    collect_swap
    check "swap total (Mo)" "$SWAP_TOTAL_MB" "v >= 0"
    check "swap utilise (Mo)" "$SWAP_USED_MB" "v >= 0"
    collect_throttle
    check "CPU_Speed_Limit" "$SPEED_LIMIT"  "v > 0 && v <= 100"
    check "cause du bridage" "$THROTTLE_CAUSE" \
          'v ~ /^(aucun|chaleur|alimentation|inconnue)$/'
    check "source du courant" "$POWER_SOURCE" \
          'v ~ /^(secteur|batterie|inconnue)$/'

    printf '\n%sPrivileges%s\n' "$C_BOLD" "$C_RESET"
    if [ "$HAS_SUDO" = "1" ]; then
        printf '  %sOK  %ssudo actif\n' "$C_GRN" "$C_RESET"
        TESTS_OK=$(( TESTS_OK + 1 ))
        collect_thermal
        # Meme definition que celle emise dans "sensors.available" : le
        # self-test et le document ne peuvent pas juger differemment du meme
        # fait.
        if sensors_available; then
            printf '  %sOK  %spowermetrics : temp=%s fan=%s watts=%s\n' \
                "$C_GRN" "$C_RESET" "${TEMP_C:-n/d}" "${FAN_RPM:-n/d}" "${POWER_W:-n/d}"
            TESTS_OK=$(( TESTS_OK + 1 ))
        else
            printf '  %s--  %spowermetrics n'"'"'expose ni temperature ni ventilateur sur ce materiel\n' \
                "$C_YLW" "$C_RESET"
            printf '      %sle bridage CPU (%s%%) reste l'"'"'indicateur thermique de reference%s\n' \
                "$C_DIM" "$SPEED_LIMIT" "$C_RESET"
        fi
    else
        printf '  %s--  %ssudo inactif : temperature, ventilateurs et purge indisponibles\n' \
            "$C_YLW" "$C_RESET"
    fi

    printf '\n%sRendu%s\n' "$C_BOLD" "$C_RESET"
    check "largeur terminal" "$(term_width)" "v >= 60"
    check "to_mb(2.5G)"      "$(to_mb 2.5G)" "v == 2560"
    check "to_mb(512M-)"     "$(to_mb 512M-)" "v == 512"
    check "to_mb(1024K)"     "$(to_mb 1024K)" "v == 1"

    printf '\n%sSortie JSON%s\n' "$C_BOLD" "$C_RESET"
    # analyze() n'est autrement appelee que par run_tui et run_report : sans
    # cet appel, "diagnostics" et "verdict" seraient valides a vide (tableau
    # vide, niveau 0 par defaut) au lieu de refleter l'etat reellement
    # collecte ci-dessus. Un document valide mais incomplet ne prouve rien.
    analyze
    local json_status
    json_status=$(emit_json | python3 -m json.tool >/dev/null 2>&1 && echo 1 || echo 0)
    check "document JSON valide" "$json_status" "v == 1"
    check "verdict.level dans les bornes" "$VERDICT_LEVEL" "v >= 0 && v <= 3"

    printf '\n'
    if [ "$TESTS_KO" -eq 0 ]; then
        printf '%s%s tests reussis, aucun echec.%s\n\n' "$C_BGRN" "$TESTS_OK" "$C_RESET"
        return 0
    fi
    printf '%s%s reussis, %s echecs.%s\n\n' "$C_BRED" "$TESTS_OK" "$TESTS_KO" "$C_RESET"
    return 1
}

# ---------------------------------------------------------------------------
# sudo, nettoyage, aide
# ---------------------------------------------------------------------------

HAS_SUDO=0
SUDO_KEEPALIVE_PID=""

ensure_sudo() {
    # Ces trois printf s'adressent a la personne devant le terminal, pas au
    # document JSON : stdout ne porte que les donnees produites par l'outil
    # (le rendu temps reel/--report inclus, qui EST l'interface), stderr
    # porte ce qui commente son fonctionnement. Sans cette distinction,
    # "--json" invoque sans "--no-sudo" et sans ticket sudo en cache
    # ecrirait ce texte sur le flux qu'un programme s'attend a decoder.
    if sudo -n true 2>/dev/null; then
        HAS_SUDO=1
    else
        printf '%sCe moniteur a besoin de sudo pour lire la temperature du processeur,\n' "$C_BOLD" >&2
        printf 'la vitesse des ventilateurs et pour liberer la memoire.%s\n\n' "$C_RESET" >&2
        if sudo -v; then
            HAS_SUDO=1
        else
            printf '%sSudo refuse. Relance sans --sudo pour un fonctionnement degrade.%s\n' \
                "$C_RED" "$C_RESET" >&2
            exit 1
        fi
    fi

    # Maintient le ticket sudo en vie pendant toute la session
    ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
    SUDO_KEEPALIVE_PID=$!
}

# Elevation opportuniste : reutilise un ticket sudo deja en cache s'il en
# existe un, n'en demande jamais, et n'echoue jamais.
#
# C'est le contrat du mode --json. La conception place ce mode en amont d'une
# application graphique ("monitor_mac.sh --json -> ScriptSource") et pose que
# cette application est utilisable sans jamais taper de mot de passe : une
# sortie destinee a un programme ne peut pas dependre d'une invite
# interactive. Sans ticket, "sudo -v" bloquait sur un terminal absent et le
# script sortait en erreur sans avoir emis une seule ligne.
#
# Le mode degrade n'est pas silencieux pour autant : il est annonce dans le
# document lui-meme par "sensors": { ..., "available": false }, donc en bande
# et sur le flux que le consommateur lit deja. Rien n'est ecrit sur stderr -
# un echantillonnage toutes les deux secondes y deverserait le meme
# avertissement en boucle pour un etat parfaitement normal.
#
# Pas de keepalive ici : --json emet un document puis rend la main, la
# fenetre de vie du processus est plus courte que le premier reveil du
# rafraichisseur.
try_sudo_quiet() {
    if sudo -n true 2>/dev/null; then
        HAS_SUDO=1
    else
        HAS_SUDO=0
    fi
    return 0
}

cleanup() {
    # Meme principe que dans ensure_sudo : le reaffichage du curseur et la
    # reinitialisation couleur s'adressent au terminal qui recupere la main,
    # pas au document produit par l'outil. Les envoyer sur stderr plutot que
    # de les conditionner au mode (essaye d'abord, puis retire ici) regle le
    # probleme une fois pour toutes : aucun mode present ou futur n'a besoin
    # d'une garde specifique pour que stdout reste pur. En usage interactif,
    # stderr rejoint le meme terminal que stdout, donc rien ne change a
    # l'ecran ; en "--json > fichier", ce texte continue d'apparaitre sur le
    # terminal de l'utilisateur au lieu de polluer le document capture.
    tput cnorm >&2 2>/dev/null
    printf '%s' "${C_RESET:-}" >&2
    [ -n "$SUDO_KEEPALIVE_PID" ] && kill "$SUDO_KEEPALIVE_PID" 2>/dev/null
    [ -n "$PROC_FILE" ] && rm -f "$PROC_FILE" "$PROC_FILE.raw" "$PROC_FILE.names" 2>/dev/null
}

usage() {
    cat <<EOF
monitor_mac.sh $VERSION - moniteur systeme facon htop pour macOS

USAGE
    sudo ./monitor_mac.sh [options]

MODES
    (defaut)         interface temps reel, rafraichie toutes les ${INTERVAL}s
    --report         diagnostic unique puis proposition d'arreter des processus
    --self-test      verifie que chaque parseur fonctionne sur cette version de macOS
    --json           emet l'etat complet en JSON sur la sortie standard,
                     puis rend la main. Destine aux programmes : ni couleur,
                     ni mise en forme. N'exige jamais sudo : sans ticket deja
                     en cache, le document est emis en mode degrade avec
                     "sensors.available": false. Schema documente dans
                     docs/superpowers/specs/

OPTIONS
    --interval N     intervalle de rafraichissement en secondes (defaut ${INTERVAL})
    --top N          nombre de processus affiches (defaut ${TOP_N})
    --sort CLE       tri initial : score | cpu | mem | power (defaut score)
    --no-sudo        fonctionne sans privileges : pas de temperature ni de purge
    --no-color       desactive les couleurs
    -h, --help       affiche cette aide

TOUCHES (mode temps reel)
    k    arreter un processus (numero de ligne ou PID)
    p    liberer la memoire inactive (purge)
    s    changer la cle de tri
    r    rafraichir immediatement
    q    quitter

LECTURE DES INDICATEURS
    CPU      la barre est en deux segments : "|" le temps utilisateur, "#" le
             temps noyau. Leur rapport vaut le chiffre total. Beaucoup de "|"
             = des applications qui calculent, c'est du travail utile.
             Beaucoup de "#" = la machine s'occupe d'elle-meme : processus qui
             redemarre en boucle, attente disque, ou bridage thermique. Le
             coupable n'est alors pas forcement dans le tableau, qui classe par
             CPU accumule : un processus qui meurt toutes les 5 secondes n'en
             accumule aucun. Regardez ~/Library/Logs/DiagnosticReports.
    LOAD     trois moyennes : 1 min / 5 min / 15 min, suivies de la tendance.
             C'est la pente qui informe, pas le nombre : 50 en baisse depuis 75
             est une machine qui se degage, 50 en hausse depuis 20 une machine
             qui s'enfonce. Au-dela de 100% la barre est pleine quoi qu'il
             arrive et son remplissage passe a "=" pour le signaler.
    THRM     part de performance perdue a cause de la chaleur. macOS bride le
             processeur quand il chauffe : 0% = pas de bridage, 80% = le CPU
             ne tourne qu'a 20% de sa vitesse. C'est le signe le plus direct
             que le Mac surchauffe.
    SWAP     memoire deportee sur le disque. Des que ce chiffre monte, la RAM
             est saturee et tout ralentit.
    ENERGIE  impact energetique tel que le calcule le Moniteur d'activite.
    SCORE    CPU% + 10 par Go resident + la moitie de l'impact energie.
             Un processus est marque ! au-dela de ${THRESH_SCORE}, ou ${THRESH_CPU}% de CPU,
             ou $(( THRESH_MEM_MB / 1024 )) Go de memoire.

MARQUEURS
    !        processus en surcharge
    P        processus systeme protege : son arret est refuse
    P!       protege ET en surcharge : il pese sur la machine mais on ne peut
             pas l'arreter. Cherchez plutot ce qui le fait travailler
             (WindowServer suit les fenetres et animations a l'ecran).

EOF
}

# ---------------------------------------------------------------------------
# Point d'entree
# ---------------------------------------------------------------------------

# Permet de sourcer le script pour tester ses fonctions isolement :
#   MONITOR_MAC_LIB=1 . ./monitor_mac.sh
# Les fonctions sont alors definies, mais rien ne s'execute.
if [ "${MONITOR_MAC_LIB:-0}" = "1" ]; then
    return 0 2>/dev/null || exit 0
fi

WANT_SUDO=1

while [ $# -gt 0 ]; do
    case "$1" in
        --report)     MODE="report" ;;
        --self-test|--selftest) MODE="selftest" ;;
        --json)       MODE="json"; USE_COLOR=0 ;;
        --interval)   INTERVAL="${2:-2}"; shift ;;
        --top)        TOP_N="${2:-10}"; shift ;;
        --sort)       SORT_KEY="${2:-score}"; shift ;;
        --no-sudo)    WANT_SUDO=0 ;;
        --no-color)   USE_COLOR=0 ;;
        -h|--help)    setup_colors; usage; exit 0 ;;
        *) printf 'Option inconnue : %s\n' "$1" >&2
           printf 'Utilise --help pour la liste des options.\n' >&2; exit 2 ;;
    esac
    shift
done

case "$(uname -s)" in
    Darwin) ;;
    *) printf 'Ce script est specifique a macOS.\n' >&2; exit 1 ;;
esac

case "$INTERVAL" in ''|*[!0-9]*) INTERVAL=2 ;; esac
[ "$INTERVAL" -lt 1 ] && INTERVAL=1
case "$TOP_N" in ''|*[!0-9]*) TOP_N=10 ;; esac
[ "$TOP_N" -lt 1 ] && TOP_N=10
case "$SORT_KEY" in score|cpu|mem|power) ;; *) SORT_KEY="score" ;; esac

setup_colors
trap cleanup EXIT INT TERM

PROC_FILE=$(mktemp -t monitor_mac) || { printf 'mktemp a echoue.\n' >&2; exit 1; }
: > "$PROC_FILE"

collect_static

# --json ne reclame jamais de privileges : au mieux il reutilise un ticket
# deja en cache, sinon il emet le document en mode degrade. Les autres modes
# gardent l'invite : ils s'adressent a une personne, qui peut repondre.
if [ "$WANT_SUDO" = "1" ]; then
    if [ "$MODE" = "json" ]; then
        try_sudo_quiet
    else
        ensure_sudo
    fi
fi

case "$MODE" in
    selftest) run_selftest ;;
    report)   run_report ;;
    json)     run_json ;;
    tui)      run_tui ;;
esac
