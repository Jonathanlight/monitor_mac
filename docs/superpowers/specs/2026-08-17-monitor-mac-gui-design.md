# Monitor Mac.app — conception

**Date** : 17 août 2026
**État** : conception validée, prête pour le plan d'implémentation

## 1. Objectif

Donner une interface graphique native à `monitor_mac.sh` : une fenêtre macOS où
l'on voit l'état de la machine en continu, où l'on déclenche les actions d'un
clic, et qui prévient quand quelque chose se dégrade.

L'origine du besoin est concrète. Dans la nuit du 17 août 2026, une boucle de
crash `php-fpm` tournait depuis plusieurs jours sur cette machine — un processus
qui mourait et renaissait toutes les neuf secondes, invisible dans tout
classement par CPU puisqu'il n'en accumulait aucun. Elle a produit 3196 rapports
de crash avant d'être découverte. Une application qui surveille en permanence
aurait signalé la boucle le premier jour.

## 2. Décisions actées

| Décision | Choix | Raison |
|---|---|---|
| Forme | Fenêtre native SwiftUI | place à l'écran pour la liste des processus et les courbes ; vraie `.app` double-cliquable |
| Moteur | API macOS natives + `ps` pour les processus | mesuré : 1,1 s par échantillon contre 44 s par le script (voir §12) |
| Privilèges | à la demande, action par action | l'app est utilisable sans jamais taper de mot de passe |
| Périmètre v1 | courbes, alertes, historique persistant, export | les quatre retenus |

## 3. Architecture

```
API macOS ────┐
              ├──► NativeSource ──► Sampler ──┬──► Vues SwiftUI
ps -Ao ───────┘   (MetricsSource)  (timer)    ├──► HistoryStore ──► disque
                                               └──► AlertEngine ──► notifications
```

**Règle structurante : l'application ne parse jamais de l'affichage.** Elle lit
les mesures là où le système les publie, et ne dépend d'aucune mise en forme
destinée à un humain.

`NativeSource` implémente le protocole `MetricsSource`, seule couche qui sache
comment les mesures sont obtenues. `ScriptSource`, qui lit `monitor_mac.sh
--json`, reste un second conformant utilisable pour comparer les deux moteurs ou
diagnostiquer un écart.

### 3.1 D'où vient chaque mesure

| Mesure | Source | Coût mesuré |
|---|---|---|
| CPU global (usr/sys/idle) | `host_statistics` HOST_CPU_LOAD_INFO | 18 ms |
| Mémoire, wired, compressée | `host_statistics64` HOST_VM_INFO64 | < 1 ms |
| Charge 1/5/15 min | `getloadavg` | < 1 ms |
| Bridage (`CPU_Speed_Limit`) | `IOPMCopyCPUPowerStatus` | 32 ms |
| Batterie (charge, source) | `IOPSCopyPowerSourcesInfo` | 15 ms |
| Liste des processus | `ps -Ao pid,uid,time,rss,comm` | 1035 ms |
| Santé batterie (cycles, condition) | `system_profiler` | 3 s, lu une fois |
| Température, ventilateurs | `powermetrics` | privilèges requis, à la demande |

**Pourquoi `ps` et non les API natives pour les processus.** `proc_pid_rusage`
et `proc_pidinfo` sont refusés par macOS sur les processus appartenant à un autre
utilisateur. Mesuré sur cette machine : 445 processus lisibles sur 750, et les
absents sont précisément `WindowServer`, `kernel_task` et `launchd` — les premiers
consommateurs. Une liste amputée de son sommet ne vaut rien pour un moniteur. `ps`
les voit tous, sans privilèges, pour 1 s.

**Le pourcentage CPU par processus** se calcule par différence de temps cumulé
entre deux échantillons consécutifs, jamais en lisant la colonne `%CPU` de `ps` —
celle-ci rapporte une moyenne depuis le lancement du processus, ce qui masque
aussi bien un pic récent qu'une accalmie.

### 3.2 Ce que le moteur natif ne peut pas fournir

**L'impact énergétique par processus.** `ps: power: keyword not found` — cette
mesure n'existe que dans `top -stats power`, c'est-à-dire dans l'outil dont on
s'éloigne parce qu'il coûte 23 secondes. Elle est donc perdue, et c'est le prix
assumé du changement de moteur.

Conséquence directe sur le score : le script le calcule comme
`CPU% + 10 par Go résident + la moitié de l'impact énergie`, le moteur natif
comme `CPU% + 10 par Go résident`. **Les deux scores divergeront toujours**, et
un processus économe en énergie remontera légèrement dans le classement natif.
Ce n'est pas un défaut à corriger : c'est une différence à connaître quand on
compare les deux sorties. Le banc d'essai ne compare donc jamais les scores ni
l'ordre des processus, seulement les mesures qui ont la même définition des deux
côtés.

## 4. Contrat JSON

### 4.1 Schéma

```json
{
  "version": 1,
  "timestamp": "2026-08-17T03:45:12+02:00",
  "host": { "ncpu": 16, "mem_total_mb": 32768, "os": "26.6", "arch": "x86_64" },
  "cpu":  { "busy": 46.1, "usr": 9.82, "sys": 37.8, "idle": 53.9 },
  "load": { "m1": 3.2, "m5": 11.0, "m15": 23.5, "pct": 20, "trend": "en baisse" },
  "mem":  { "used_mb": 22528, "total_mb": 32768, "wired_mb": 3379,
            "compressed_mb": 1434, "pct": 68 },
  "swap": { "used_mb": 476, "total_mb": 2048, "pct": 23 },
  "throttle": {
    "speed_limit": 20,
    "level": "critique",
    "cause": "alimentation",
    "power_source": "batterie",
    "battery": { "pct": 26, "condition": "Service Recommended", "cycles": 1577 }
  },
  "sensors": { "temp_c": 68.32, "fan_rpm": 5619, "power_w": 4.41, "available": true },
  "verdict": { "level": 3, "label": "SURCHARGE" },
  "procs": [
    { "pid": 235, "name": "WindowServer", "cpu": 40.0, "mem_mb": 758,
      "power": 40.0, "score": 67.4, "guilty": true, "protected": true }
  ],
  "diagnostics": [
    { "code": "throttle", "severity": 3,
      "message": "Le CPU est bridé à 20% de sa vitesse (80% de performance perdue)." },
    { "code": "throttle_cause_power", "severity": 3,
      "message": "Cause : l'alimentation, pas la chaleur…" }
  ]
}
```

### 4.2 Points d'implémentation

**Échappement.** Les noms de processus peuvent contenir guillemets, antislashs et
UTF-8. Une fonction d'échappement dédiée est obligatoire — jamais de
concaténation naïve. C'est le seul endroit du script où une chaîne non maîtrisée
entre dans un format structuré.

**Diagnostics structurés.** `analyze()` produit aujourd'hui `DIAG_LINES`, une
chaîne de texte destinée à l'affichage. Elle doit désormais alimenter en parallèle
une liste `{code, severity, message}`. Sans ça, l'application devrait re-parser du
texte formaté — exactement ce que le mode JSON existe pour éviter. Le `code` est
un identifiant stable que `AlertEngine` peut tester ; le `message` reste la phrase
lisible.

**Capteurs.** `sensors.available` vaut `false` sans privilèges, et les trois
valeurs sont alors nulles. L'application affiche l'invite d'activation plutôt que
des zéros trompeurs.

**Validation.** Le self-test gagne un cas qui passe la sortie à
`python3 -m json.tool`. Si le JSON casse, les tests le disent avant l'application.

### 4.3 Énumérations

Ces champs sont des ensembles fermés. Ils deviennent des `enum` Swift, donc toute
valeur imprévue fait échouer le décodage — et c'est voulu : mieux vaut une erreur
franche qu'un état silencieusement mal interprété.

| Champ | Valeurs |
|---|---|
| `load.trend` | `en hausse`, `en baisse`, `stable` |
| `throttle.level` | `normal`, `modere`, `eleve`, `critique` |
| `throttle.cause` | `aucun`, `chaleur`, `alimentation`, `inconnue` |
| `throttle.power_source` | `secteur`, `batterie`, `inconnue` |
| `verdict.level` | `0` sain, `1` correct, `2` tendu, `3` surcharge |
| `verdict.label` | `SAIN`, `CORRECT`, `TENDU`, `SURCHARGE` |
| `diagnostics[].severity` | même échelle 0–3 que `verdict.level` |

`throttle.battery.condition` n'est **pas** une énumération : c'est la chaîne
rendue par `system_profiler`, dont Apple peut changer le libellé. Elle est
transportée telle quelle et comparée à une liste de valeurs connues côté
application, avec repli sur « inconnue » plutôt qu'échec.

## 5. Composants

| Composant | Responsabilité | Dépend de |
|---|---|---|
| `MetricsSource` | protocole : produire un `Snapshot` | — |
| `NativeSource` | lit les API macOS et `ps`, assemble le `Snapshot` | `MetricsSource` |
| `SystemMetrics` | CPU, mémoire, charge, bridage, batterie via API | — |
| `ProcessSampler` | `ps` + différence de temps cumulé entre échantillons | — |
| `Scoring` | seuils, score, processus protégés, diagnostics | `Snapshot` |
| `ScriptSource` | lance `monitor_mac.sh --json`, décode (comparaison, diagnostic) | `MetricsSource` |
| `Sampler` | boucle de rafraîchissement, publie l'état | `MetricsSource` |
| `HistoryStore` | anneau mémoire + persistance disque | `Snapshot` |
| `AlertEngine` | règles de seuil, détection de boucle de crash | `Snapshot` |
| `PrivilegedRunner` | élévation à la demande | — |
| `CrashLoopDetector` | surveille les rapports de crash et `launchctl` | — |
| `KillAction` | refus (PID recyclé, protégé, soi-même) puis SIGTERM/SIGKILL | `Scoring` |

Chaque composant est testable seul : `Sampler` accepte n'importe quel
`MetricsSource`, donc un faux en test ; `AlertEngine` est une fonction pure d'un
`Snapshot` et d'un état antérieur vers une liste d'alertes.

## 6. Interface

> Le tri de la liste et l'âge des mesures sont précisés par l'amendement §16.2
> et §16.3.

Fenêtre à quatre onglets : **Surveillance**, **Espace disque**, **Explorateur** et
**Applications**.
L'onglet Surveillance compte quatre zones, de haut en bas :

1. **Jauges** — CPU (segments utilisateur/noyau distincts), LOAD, RAM, SWAP,
   THRM. Chacune avec sa sparkline des dernières minutes.
2. **Bandeau de diagnostic** — les messages de `diagnostics`, couleur selon
   sévérité.
3. **Liste de processus** — triable par score, CPU, mémoire ou énergie ; bouton
   d'arrêt par ligne ; les processus protégés affichent un cadenas au lieu du
   bouton.
4. **Barre d'actions** — purger la RAM, exporter le rapport, réglages.

La sémantique visuelle du terminal est conservée : un processus en surcharge est
marqué, un processus protégé est identifiable, et les deux états se cumulent — un
processus protégé peut parfaitement être celui qui pèse.

L'onglet **Espace disque** affiche l'espace libre du volume en tête, puis les
emplacements connus de l'utilisateur (caches, simulateurs, Docker, journaux…),
triés par taille décroissante. Chaque ligne donne la place occupée, une
explication, un niveau de risque et une action de nettoyage confirmée ; l'espace
rendu est mesuré après coup, jamais estimé. Le catalogue compte aussi Gradle,
Cargo, Pub, CocoaPods, Bun, les modules Go (vidés par `go clean -modcache`),
Hugging Face (« à vérifier ») et DeviceSupport ; « Autres caches d'outils »
exclut désormais Hugging Face.

> Le catalogue, les actions, la mise en page et les autorisations macOS de cet
> onglet sont décrits dans la conception du 22 décembre 2026
> (`docs/superpowers/specs/2026-12-22-diagnostic-espace-disque-design.md`,
> §4 à §8). Le bouton « Vider les caches » n'existe plus dans la barre
> d'actions (même document, §8.3) : elle ne garde que « Libérer la mémoire »
> et les autres actions du point 4.

L'onglet **Explorateur** analyse le dossier personnel à la demande. Il affiche
les éléments triés par taille décroissante, qu'on parcourt en descendant d'un
niveau. Pour chaque élément, on peut l'afficher dans le Finder ou le mettre à la
Corbeille, après confirmation. Les éléments protégés (dossiers standard de
premier niveau, éléments cachés de premier niveau (`~/.ssh`, `~/.config`…),
`~/Library` et son premier niveau) ne proposent que l'affichage dans le
Finder. Le dossier personnel lui-même, les bibliothèques Apple (Photos,
Musique, TV) et les emplacements du catalogue (avec le renvoi vers Espace
disque) sont aussi protégés ; la Corbeille est désactivée pendant une analyse.
L'explorateur reconnaît les données de certains outils (installations Rust,
versions de Node, modèles Ollama, données Android, archives Xcode) et les
explique sous leur ligne. Une vue « node_modules » liste les dépendances de
projet trouvées, triées par taille, et permet de les mettre à la Corbeille une
à une ou toutes ensemble ; un `node_modules` incomplet est exclu de « Tout ».

> Le parcours, les actions et les règles de cet onglet sont décrits dans la
> conception du 22 décembre 2026
> (`docs/superpowers/specs/2026-12-22-explorateur-disque-design.md`). La
> reconnaissance des données d'outils et la vue « node_modules » sont décrites
> dans `docs/superpowers/specs/2026-12-22-catalogue-etendu-design.md` (chantier C,
> §5 et §6).

L'onglet **Applications** liste les applications installées par l'utilisateur
(`/Applications` et `~/Applications`), triées par taille. Pour une app choisie,
il cherche ses traces dans le compte (réglages, caches, données, agents de
lancement) et dans `/Library`, puis les présente groupées sous « Votre compte »
et « Système ».

Une case n'est cochée d'avance que pour une trace du compte dont le nom est
l'identifiant de l'app ou `group.<identifiant>` (ou commence par l'un d'eux
suivi d'un point), et seulement si la signature de l'app est valide et ancrée
chez Apple. Elle reste décochée si une autre copie de l'app reste installée, si
le nom correspond à l'identifiant plus long d'une autre app, ou si l'identifiant
est inhabituel (détail : spec de la désinstallation, §5 et §9). Les traces
système ne sont jamais cochées d'avance. Après confirmation, tout part à la Corbeille. Les
processus de l'app sont arrêtés d'abord, par `KillAction` ; un service système
déjà lancé ne s'arrête qu'au redémarrage, que l'app recommande.

Les règles de recherche, la désinstallation et le bilan sont décrits dans
`docs/superpowers/specs/2026-12-22-desinstallation-design.md` (§2, §5, §6 et §9).

## 7. Privilèges

Trois fonctions exigent `sudo` : température, vitesse des ventilateurs (via
`powermetrics`) et purge de la mémoire inactive. L'arrêt d'un processus de
l'utilisateur n'en demande pas.

`PrivilegedRunner` déclenche le dialogue d'authentification natif de macOS
(`osascript … with administrator privileges`), qui accepte Touch ID. L'invite
n'apparaît qu'au clic sur une action qui l'exige.

**Contrainte de sécurité :** les commandes élevées sont écrites en dur dans le
code. Aucune saisie utilisateur, aucun nom de processus, aucun PID n'est
interpolé dans une chaîne passée à `osascript` — un nom de processus est une
donnée non maîtrisée, et l'y injecter ouvrirait une exécution de commande
arbitraire avec les droits administrateur.

La désinstallation (onglet Applications) ne passe pas par `PrivilegedRunner`.
Pour les éléments système, elle pilote le Finder par un `osascript` **non
élevé** : le texte du script est une constante, et les chemins ne sont passés
qu'en arguments (`on run argv`), jamais écrits dans le script. Le Finder lui-même
demande le mot de passe. Ce n'est donc pas une élévation de privilèges par
l'app, et aucune donnée du disque n'entre dans le texte d'un script ni dans une commande élevée.

## 8. Alertes

### 8.1 Règles

| Code | Condition | Sévérité |
|---|---|---|
| `crash_loop` | ≥ 3 rapports du même processus en 5 min | critique |
| `overload` | CPU > 85 % et charge > 200 % pendant 60 s | avertissement |
| `throttle_critical` | `speed_limit` ≤ 40 | avertissement |
| `sys_dominant` | `sys` > 40 % et `sys` > 2 × `usr` pendant 60 s | avertissement |
| `swap_pressure` | swap > 1 Go | avertissement |
| `battery_service` | condition batterie dégradée | information, une seule fois |

**Anti-répétition.** Une alerte par code à la fois. Elle n'est réarmée qu'après
retour sous le seuil pendant au moins deux minutes. Un moniteur qui notifie en
boucle finit en mode silencieux, et ne sert alors plus à rien.

### 8.2 Détection de boucle de crash

C'est la fonction née de l'incident fondateur. Deux signaux croisés :

- **Rapports de crash** — surveiller `~/Library/Logs/DiagnosticReports` et
  compter, par nom de processus, les fichiers récents. Trois occurrences du même
  nom en cinq minutes constituent une boucle.
- **Compteur `runs`** — `launchctl print` expose le nombre de relances d'un
  service. S'il grimpe de plusieurs unités entre deux mesures, le service
  redémarre en boucle.

Un processus qui meurt toutes les neuf secondes n'accumule aucun temps CPU et
n'apparaît dans aucun classement. Ces deux signaux le voient. L'alerte nomme le
processus, le nombre de relances, et pointe le dossier des rapports.

## 9. Historique persistant

**Format** : JSONL en ajout seul. Lisible, inspectable avec les outils
habituels, sans dépendance ni schéma à migrer.

**Deux cadences distinctes :**

- *Mémoire* — anneau de 180 points à 2 s, soit 6 minutes, pour les sparklines.
  **Remplacé par 360 points à 1 s** (même fenêtre de 6 minutes) : les jauges
  battent désormais à 1 s, voir §16.3.
- *Disque* — une ligne toutes les 10 s. À 2 s on écrirait 8,6 Mo par jour pour un
  détail que personne ne relit ; à 10 s c'est environ 1,7 Mo par jour.

**Emplacement** : `~/Library/Application Support/MonitorMac/history-AAAA-MM-JJ.jsonl`,
un fichier par jour, rotation à 7 jours.

## 10. Construction

`swift build` via SwiftPM, puis `make_app.sh` assemble le bundle :

```
Monitor Mac.app/Contents/
├── Info.plist          (identifiant, version, catégorie, LSUIElement=false)
├── MacOS/MonitorMac    (binaire compilé)
└── Resources/          (icône)
```

Signature ad-hoc (`codesign -s -`), suffisante pour un usage personnel. Aucune
étape ne demande d'ouvrir Xcode : tout se fait en ligne de commande, et le
résultat est une application double-cliquable.

## 11. Tests

Développement en TDD.

**Script** — validation du JSON par `python3 -m json.tool` dans le self-test ;
vérification de l'échappement sur un nom de processus contenant guillemet et
UTF-8 ; présence des clés obligatoires.

**Swift** — décodage d'un instantané de référence ; chaque règle d'`AlertEngine`
(déclenchement, non-déclenchement, anti-répétition) ; anneau d'historique
(remplissage, débordement, rotation de fichiers) ; `CrashLoopDetector` sur un
dossier de rapports simulé.

Les tests Swift n'appellent jamais le vrai script : `Sampler` reçoit un
`MetricsSource` de test. Le seul point de contact réel avec le système est un test
d'intégration qui exécute `monitor_mac.sh --json` une fois et vérifie que le
décodage aboutit.

## 12. Limites connues

**L'intervalle réel est bien pire que 2 secondes — mesuré, pas estimé.**

Cette section annonçait un plancher de 2 s, en raisonnant sur `top -l 2 -s 1`
qui a besoin de deux échantillons espacés d'une seconde. La mesure sur la
machine réelle, une fois le mode `--json` livré, dit autre chose :

| Étape | Durée mesurée |
|---|---|
| `top -l 2 -s 1` | **23 s** |
| `system_profiler SPPowerDataType` | 3 s |
| reste de la collecte | ~18 s |
| **`--json` complet** | **44 s** |

La cause est le bridage à 20 % de la vitesse nominale : chaque commande prend
cinq fois plus de temps, et c'est précisément quand la machine souffre qu'on
veut la regarder. Un moniteur qui met 44 secondes à rendre son verdict est
inutilisable à l'instant où il servirait.

**Décision prise : le moteur passe en natif.** Le protocole `MetricsSource`
avait justement été prévu pour rendre ce basculement possible sans toucher
l'interface. Mesures comparées, même machine, même bridage :

| Moteur | Coût par échantillon | Processus visibles |
|---|---|---|
| `monitor_mac.sh --json` | 44 000 ms | tous |
| **API natives + `ps`** | **1 100 ms** | **tous** |
| API natives seules | 100 ms | 445 / 750 |

**Limite qui subsiste : `ps` coûte 1 seconde.** C'est le poste dominant du
nouveau moteur, et il n'y a pas mieux sans privilèges — les API natives par
processus sont refusées sur ce qui ne nous appartient pas. Un rafraîchissement à
2 s reste donc atteignable, mais avec une seconde de collecte à chaque tour.

Deux conséquences pour l'interface : les jauges globales (CPU, mémoire, charge,
bridage) peuvent se rafraîchir bien plus vite que la liste des processus, et il
serait dommage de les faire attendre — les deux cadences doivent être découplées.
Et sur une machine non bridée, ces mesures sont environ cinq fois plus basses ;
elles décrivent le pire cas, pas le cas courant.

**Autorisation « Accès complet au disque » perdue à chaque reconstruction.**

L'app est signée ad hoc par `make_app.sh`, et macOS lie l'autorisation « Accès
complet au disque » à l'empreinte du binaire. **Chaque reconstruction la fait
perdre** : il faut la réaccorder dans Réglages › Confidentialité › Accès complet
au disque après chaque `make_app.sh`. Tant qu'elle manque, certaines entrées de
l'onglet Espace disque (Docker, Corbeille, Téléchargements selon les cas)
affichent « Accès refusé par macOS » au lieu d'une taille, avec un bouton qui
ouvre le réglage. L'app ne demande pas cet accès au démarrage. Voir la
conception du 22 décembre 2026
(`docs/superpowers/specs/2026-12-22-diagnostic-espace-disque-design.md`, §8.4).

**Autorisation Automatisation (piloter le Finder) perdue à chaque reconstruction.**

La désinstallation d'une app qui a des éléments système demande à macOS
l'autorisation de piloter le Finder (Réglages › Confidentialité et sécurité ›
Automatisation). Elle est liée à la signature ad hoc, comme l'accès complet au
disque : **chaque reconstruction la fait perdre**, et il faut la réaccorder
après chaque `make_app.sh`. Si elle est refusée, le lot système échoue
explicitement et les éléments du compte restent traités. Voir
`docs/superpowers/specs/2026-12-22-desinstallation-design.md`, §9.3.

## 13. Découpage de l'implémentation

Le périmètre est conséquent pour un seul cycle. Quatre étapes livrables
séparément, chacune vérifiable :

1. ~~**Mode `--json`**~~ — **livré** (fusionné le 17 août 2026, 15 commits,
   120 tests unitaires et 22 tests système). `monitor_mac.sh --json` est
   scriptable et son contrat est verrouillé par des tests. Il n'est plus le
   moteur de l'application, mais reste utile en ligne de commande et comme
   référence pour valider le moteur natif.
2. ~~**Moteur natif**~~ — **livré** (fusionné le 17 août 2026, 15 commits,
   71 tests Swift). `MetricsSource`, `NativeSource`, `SystemMetrics`,
   `ProcessSampler`, `Scoring` et l'exécutable `monitor-native` produisent un
   `Snapshot` en ~260 ms au repos. `ConcordanceTests` fait tourner les deux
   moteurs côte à côte : c'est ce test qui a manqué le plus longtemps, son
   absence ayant laissé passer un signal thermique circulaire à travers six
   revues.
3. **Application minimale** — `Sampler`, jauges, liste de processus, bundle
   `.app`. Pas d'alertes, pas d'historique disque.
4. **Actions et privilèges** — arrêt de processus, purge mémoire, activation des
   capteurs, `PrivilegedRunner`.
5. **Alertes et historique** — `AlertEngine`, `CrashLoopDetector`,
   `HistoryStore`, export du rapport.

Le moteur natif précède l'interface, et sans écran : il se valide en comparant
sa sortie à celle du script, déjà éprouvée. Construire les vues d'abord
reviendrait à déboguer deux choses inconnues à la fois.

## 14. Hors périmètre v1

Icône de barre de menus, graphiques historiques longue durée avec zoom, surveillance
de plusieurs machines, distribution signée et notariée.

Le moteur Swift natif figurait ici : §12 l'a fait entrer dans le périmètre le
jour même, sur mesure, et il est livré depuis. Les deux phrases se
contredisaient — c'est celle-ci qui avait tort.

## 15. Livrables

> Cette arborescence a été écrite avant que `MonitorCore` n'existe. Le
> découpage effectif est en trois couches, voir §16.6.

```
monitor_mac/
├── monitor_mac.sh                  (+ mode --json, diagnostics structurés)
├── app/
│   ├── Package.swift
│   ├── make_app.sh
│   ├── Sources/MonitorCore/        (livré) mesure et jugement
│   ├── Sources/MonitorApp/         Sampler, HistoryStore, AlertEngine,
│   │                               CrashLoopDetector, PrivilegedRunner,
│   │                               KillAction  — aucune dépendance SwiftUI
│   ├── Sources/MonitorMac/         point d'entrée et vues seulement
│   │                               GaugesView, ProcessListView,
│   │                               DiagnosticView, ToolbarView, SettingsView
│   ├── Sources/monitor-native/     (livré) banc d'essai en ligne de commande
│   └── Tests/                      MonitorCoreTests, MonitorAppTests
└── docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md
```

## 16. Amendement du 17 août 2026 — étapes 3 à 5

Le moteur natif livré, l'application est reprise d'un bloc : étapes 3, 4 et 5
ensemble, livrées en trois jalons constatables (l'app affiche, l'app agit,
l'app alerte et retient). Six décisions ont été prises avant d'écrire le plan.
Elles priment sur les sections qu'elles nomment.

### 16.1 Le `Snapshot` s'encode au schéma §4.1

*Prime sur : l'encodage implicite du contrat.*

`Snapshot` encodait en `camelCase` à plat (`speedLimit`, `processes`) là où §4.1
définit un schéma `snake_case` imbriqué (`speed_limit`, `host{}`, `procs[]`),
celui que `monitor_mac.sh --json` émet déjà. Les deux documents n'étaient donc
pas interchangeables, et §4.1 décrivait un contrat que l'application ne
respectait pas.

`Snapshot` reçoit des `CodingKeys` et des conteneurs imbriqués pour émettre
exactement §4.1, **nuls explicites compris** — ce qui tranche du même coup la
question `nil` contre `null` laissée ouverte : `JSONEncoder` omet les clés
nulles là où le script écrit `null`, et une ligne d'historique doit être lisible
par les mêmes outils qu'une sortie de script.

Conséquence utile : `ConcordanceTests` peut comparer les deux documents clé par
clé, au lieu des seuls champs choisis à la main.

Un document produit par le moteur natif peut porter `null` là où le script écrit
toujours une valeur : **`cpu`, `load`, `mem`, `swap`, `throttle.speed_limit`,
`throttle.level`, `throttle.cause`, `host.mem_total_mb` et `procs_sampled_at`**.
C'est la même règle partout — une mesure que le système n'a pas rendue vaut
`null`, jamais zéro, parce qu'un zéro se lit comme une machine saine. Chacune de
ces absences produit son diagnostic `*_unavailable` (§16.4 pour `procs`,
`cpu_unavailable` pour l'occupation processeur, qui est restée le plus longtemps
un zéro codé en dur), et aucune ne laisse le verdict au vert franc. Un lecteur
de ce format doit donc accepter `null` sur ces clés ; le script, lui, ne les
produit pas.

### 16.2 Le `Snapshot` porte tous les processus, la vue trie

*Prime sur : la troncature à `Scoring.rankingSize` dans `NativeSource`.*

§6 veut une liste triable par score, CPU, mémoire ou énergie. Trier par mémoire
une liste déjà réduite aux dix premiers par score ne donne pas les dix premiers
par mémoire : les deux exigences étaient incompatibles.

**Le tri par énergie disparaît**, et pas par choix : §3.2 établit que l'impact
énergétique par processus n'existe que dans `top -stats power`, l'outil dont ce
projet s'éloigne. La colonne n'a aucune donnée derrière elle. §6 la demandait
sans que §3.2 en ait été tiré les conséquences. Restent trois clés : score, CPU,
mémoire.

Le `Snapshot` porte donc les ~780 processus ; la vue trie et n'affiche que les
dix premiers selon la clé choisie. `Scoring` continue de compter les coupables
sur le top-10 par score — ce qui préserve la raison de la troncature (ne jamais
annoncer un coupable qu'aucune liste ne montre), à charge pour la vue de rendre
ce classement toujours atteignable. `HistoryStore` n'écrit que le top-10 par
score : l'historique n'a pas à porter 780 lignes toutes les 10 secondes.

**Le modèle en mémoire et le document encodé n'ont pas la même cardinalité, et
c'est voulu.** §16.1 veut deux documents interchangeables avec
`monitor_mac.sh --json`, où `procs` est le top-10 par score (§4.1) ; la présente
section veut que le modèle porte la liste complète, seule façon de trier par
mémoire honnêtement. `Snapshot` étant les deux à la fois, il a d'abord écrit ses
780 entrées dans `procs` là où le script en écrit dix, et les deux documents ont
cessé d'être comparables sans que `ConcordanceTests` puisse le voir — il ne
comparait que des jeux de clés, jamais des cardinalités.

L'encodage n'écrit donc que les `Scoring.rankingSize` premiers (la liste est
déjà triée par score décroissant), le modèle garde tout, et `ConcordanceTests`
asserte désormais la cardinalité des deux documents. Conséquence assumée : un
aller-retour JSON ne restitue que dix processus — c'est la définition du format
de fil, pas une perte.

### 16.3 Deux cadences, dont une qui se limite elle-même

*Prime sur : §9 (anneau de 180 points à 2 s).*

Les jauges coûtent ~100 ms, la liste de processus 1 à 1,5 s sur machine bridée
(~250 ms sinon). §12 exigeait de les découpler sans dire comment.

- **Jauges** : 1 s, cadence fixe.
- **Processus** : replanifiés après chaque échantillon à `max(2 s, 4 × coût
  mesuré)`, plafonnés à 15 s. Le moniteur ne peut jamais occuper plus d'un quart
  du temps — il ne devient pas lui-même une part du problème à l'instant où la
  machine souffre. Le plafond existe pour qu'une machine très lente ne fasse pas
  dériver la liste vers l'oubli.
- **Sparklines** : anneau de 360 points à 1 s, soit la même fenêtre de 6 minutes
  qu'avant.
- **Santé batterie** : une seule lecture au lancement, inchangé.
- **Capteurs** : horloge propre à 5 s, active seulement une fois les capteurs
  activés par l'utilisateur.

### 16.4 La fraîcheur est une donnée : `procsSampledAt`

*Prime sur : le contrat de `MetricsSource`.*

Des cadences découplées font porter au `Snapshot` une liste de processus vieille
de plusieurs secondes. Sans le dire, ce serait une mesure périmée présentée
comme fraîche — exactement ce que ce projet refuse partout ailleurs.

Le protocole porte **deux verbes**, un par horloge :

```swift
protocol MetricsSource {
    /// Instantané complet. Réutilise toujours le cache de processus.
    func snapshot() throws -> Snapshot
    /// Relance `ps` et ne met à jour que ce cache.
    func refreshProcesses() throws
}
```

Un seul verbe paramétré (`snapshot(refreshingProcesses:)`) avait d'abord été
retenu ; il cassait de deux façons à la fois, et la correction est faite.
D'une part, les deux horloges appelaient la même méthode sur la même instance,
qui porte de l'état mutable (cache de processus, compteurs CPU précédents,
santé batterie) : sur machine bridée, `ps` dure 1,5 s pour des jauges à 1,1 s,
donc le recouvrement est la règle et l'écriture d'un tableau Swift pendant sa
lecture sur un autre fil est une course sur le compteur de références —
insécurité mémoire, pas seulement valeur fausse. D'autre part le delta CPU
était consommé par les deux appelants : quand leurs cadences dérivaient jusqu'à
se rejoindre, le second calculait son delta sur quelques millisecondes et
publiait un `CPUSample` à zéro, un zéro fabriqué gravé six minutes dans la
sparkline.

Deux verbes séparés donnent **un seul publieur et un seul propriétaire du delta
CPU** : l'horloge des jauges appelle `snapshot()`, celle des processus appelle
`refreshProcesses()` et ne publie rien. Le cache reste protégé par un verrou —
il est écrit par un fil et lu par l'autre — mais ce verrou n'est jamais tenu
pendant l'exécution de `ps`.

`NativeSource` conserve le dernier échantillon de processus et le réutilise
d'un instantané à l'autre. `Snapshot` gagne `procsSampledAt`, et l'en-tête
de la liste affiche l'âge réel en permanence — pas au-delà d'un seuil, qui
créerait deux régimes d'affichage dont l'un ment par omission.

`procsSampledAt` est **optionnel**, et ses trois états sont distincts :

- `nil` — jamais mesurée. Il faut deux passages de `ps` pour connaître un taux
  (le premier n'a pas de référence et rend 0 % partout, par construction), donc
  la liste n'existe qu'au bout de 3 à 9 s. Le relevé d'amorçage n'entre pas dans
  le cache ; l'en-tête dit « première mesure en cours ». Une date posée là
  annoncerait « 0 processus · mesurés il y a 0 s » — un zéro présenté comme
  frais ;
- une date, avec `procsAvailable` vrai — l'âge réel de la mesure ;
- une date, avec `procsAvailable` faux — `ps` a échoué. La liste précédente et
  sa date sont **conservées intactes** ; l'échec se signale par `procsAvailable`
  seul, la vue affiche son bandeau et l'âge continue de grandir honnêtement.

`ScriptSource` n'a rien à découpler : le script fait tout ou rien, et son
`procsSampledAt` vaut son `timestamp`. Dégradation honnête, pas exception
cachée. Dans le document JSON, la clé absente vaut donc `timestamp` (document du
script) tandis qu'un `null` explicite veut dire « jamais mesurée » : le décodage
distingue les deux par la présence de la clé, pas par sa valeur.

### 16.5 Sémantique de l'arrêt d'un processus

*Complète : §7.*

Entre l'affichage de la liste et le clic, le noyau peut avoir réattribué le PID.
`KillAction` refuse donc avant d'agir, dans cet ordre :

1. **PID recyclé** — le nom relu ne correspond plus à celui affiché ; l'action
   est annulée et la liste rafraîchie.
2. **Processus protégé** — `Scoring.isProtected`.
3. **PID de l'application elle-même** — c'est la règle que `Scoring` avait
   refusé de porter parce qu'elle l'aurait rendu impur ; elle atterrit ici,
   comme prévu.

Puis confirmation nommée (nom et PID affichés), `SIGTERM`, 3 secondes, `SIGKILL`
si le processus tient toujours. `KillAction` reçoit sa fonction d'envoi de
signal, pour qu'aucun test ne tue jamais de vrai processus.

L'arrêt d'un processus de l'utilisateur ne passe pas par `PrivilegedRunner` et
ne demande aucun mot de passe. La contrainte de sécurité de §7 tient sans
exception : aucun PID, aucun nom de processus n'entre dans une chaîne passée à
`osascript`.

### 16.6 Trois couches, pas deux

*Prime sur : §15.*

`MonitorCore` (livré) mesure et juge. `MonitorApp` — bibliothèque **sans
SwiftUI** — porte `Sampler`, `HistoryStore`, `AlertEngine`,
`CrashLoopDetector`, `PrivilegedRunner` et `KillAction`. `MonitorMac` est un
exécutable mince réduit au point d'entrée et aux vues.

La raison est le test : §11 veut éprouver chaque règle d'`AlertEngine`, la
rotation de `HistoryStore` et `CrashLoopDetector` sur un dossier simulé. Tester
une cible exécutable en SwiftPM est inconfortable ; tout ce qui a une logique
vit donc dans une bibliothèque, et ce qui reste dans l'exécutable n'a plus rien
à tester qu'un humain qui regarde.

`AlertEngine` reste une fonction pure — `(Snapshot, [CrashSignal], AlertState)
-> ([Alert], AlertState)` — y compris pour les règles à durée : « pendant 60 s »
ne demande pas d'horloge, seulement un horodatage de début de condition dans
`AlertState`, qui porte aussi l'anti-répétition et le réarmement de §8.1.
`CrashLoopDetector` fait les entrées-sorties et **produit des faits** ; le moteur
les juge. Sans cette séparation, la fonction née de l'incident fondateur serait
la seule règle non testable.

### 16.7 Risque à lever tôt

Les notifications macOS exigent un vrai bundle avec identifiant et ne
fonctionnent pas depuis `swift run`. À vérifier par un essai jetable dès
l'étape 3, quand `make_app.sh` existera : le découvrir à l'étape 5 remettrait en
cause la livraison des alertes.

### 16.8 La barre d'actions : trois boutons, et un quatrième qui n'existera pas

*Complète §6 (barre d'actions) et §7 (privilèges). Décidé le 18 août 2026, à
livrer au jalon 2.*

La demande initiale portait sur quatre leviers : libérer la mémoire, vider les
fichiers de cache, libérer le swap, arrêter des processus. Trois sont réels, un
ne l'est pas — et c'est le quatrième qui décide de la conception de cette barre.

| Bouton | Mécanisme | Privilèges | Ce qu'il fait réellement |
|---|---|---|---|
| **Libérer la mémoire** | `purge` | `sudo` | Vide le cache disque et les pages inactives. Effet immédiat et mesurable sur `mem.pct`. |
| **Vider les caches disque** | suppression dans `~/Library/Caches` | aucun | Libère de l'**espace disque**, pas de mémoire. Les deux sont couramment confondus, l'interface doit les distinguer. *Retiré de la barre d'actions : voir le spec du 22 décembre 2026, §8.3.* |
| **Arrêter un processus** | `SIGTERM` puis `SIGKILL` | aucun | Voir §16.5 pour les trois refus préalables. |

**Le swap n'aura pas de bouton, et c'est un choix, pas un oubli.** macOS n'offre
aucun moyen supporté de libérer le swap : les fichiers de `/private/var/vm/`
sont gérés par le noyau, `dynamic_pager` n'est plus pilotable sur les versions
récentes, et les supprimer à la main casse la machine. Le seul levier est
indirect — faire baisser la pression mémoire — et même alors, le swap déjà
alloué ne rétrécit généralement qu'au redémarrage.

La jauge SWAP reste donc affichée, sans bouton, avec une phrase qui dit
pourquoi. Un bouton « libérer le swap » qui ne libérerait rien serait la faute
que ce projet passe son temps à traquer : une interface qui affirme plus que ce
que la mesure autorise.

**Contraintes sur les deux boutons destructeurs.** `purge` et la suppression de
caches modifient l'état de la machine, pas seulement son affichage :

- confirmation nommée avant exécution, disant ce qui va être supprimé et ce que
  ça ne fera pas (« vider les caches ne libère pas de mémoire ») ;
- pour les caches, un décompte de l'espace récupérable **avant** de proposer
  l'action — proposer de supprimer 0 octet est un bouton qui ment ;
- jamais de suppression dans `/System`, jamais dans `/Library/Caches` sans
  privilèges explicites ; le périmètre par défaut est le cache de l'utilisateur ;
- la contrainte de sécurité de §7 s'applique sans exception : aucun chemin, aucun
  nom, aucun PID interpolé dans une chaîne passée à `osascript`.

### 16.9 Propriété des processus et cycle de vie des capteurs

*Décidé le 18 août 2026, à livrer au jalon 2.*

**Un processus qui ne vous appartient pas affiche un cadenas, pas un bouton.**
Arrêter un processus root ou d'un autre utilisateur exige des privilèges. La v1
ne les élève jamais pour tuer : la liste lit désormais l'`uid` de chaque
processus, le compare à `getuid()`, et ceux qui ne correspondent pas portent un
cadenas avec sa raison — au même titre que les processus protégés, et
cumulables avec eux.

Le raisonnement est celui du refus dur de §16.5 : un `kill` élevé sur un PID lu
dans une liste qui bouge est irréversible, et le PID peut avoir été recyclé
entre l'affichage et le clic. La contrepartie est réelle et assumée : une boucle
de crash tourne souvent sous un compte de service, et l'application la
signalera sans pouvoir l'arrêter. Elle nommera alors la commande à taper.

`ProcessSampler` lit donc `pid,uid,time,rss,comm` au lieu de `pid,time,rss,comm`
(§3.1 : `time` et non `pcpu`, le taux étant calculé par différence entre deux
relevés). L'`uid` numérique est comparé plutôt que le nom d'utilisateur : un nom
peut être tronqué par `ps`, un uid non.

**Décision abandonnée : « les capteurs sont alimentés par un seul processus
privilégié qui diffuse ».** *Écartée le 18 août 2026, pendant le jalon 2. Ce
qui suit décrit une conception qui n'a pas été retenue et ne doit pas servir de
base au jalon 3.*

L'idée était la suivante : `powermetrics` exige `sudo` à chaque invocation, et
une invocation par échantillon redemanderait le mot de passe toutes les cinq
minutes ; le clic sur « activer les capteurs » aurait donc déclenché une seule
authentification lançant un `powermetrics` en mode continu, dont l'application
aurait lu le flux au fil de l'eau.

**Ce qui l'a tuée : §7.** `osascript … with administrator privileges` capture la
sortie et ne la diffuse pas ; le flux doit donc transiter par un fichier, ce qui
demande une redirection (`>`) et des arguments séparés par des espaces dans la
ligne élevée. Or la contrainte de sécurité de §7 impose une liste blanche stricte
(`^/[A-Za-z0-9/._-]+$`, chemin absolu sans espace ni métacaractère) sur toute
commande passée à `osascript` — et ces métacaractères sont exactement ceux dont
l'interdiction protège une exécution en root. Les portes de sortie ont toutes
été examinées et rejetées : assouplir la liste blanche défait la garantie sur le
composant le plus dangereux du projet ; écrire nous-mêmes un script à un chemin
constant puis l'élever offre une escalade vers root à quiconque écrit sous le
compte de l'utilisateur ; laisser `osascript` capturer sans redirection bloque
une heure et n'affiche rien en direct. S'y ajoute une deuxième difficulté jamais
résolue : un `powermetrics` lancé en root ne peut pas être arrêté par
l'application, et lui survivrait — un processus root orphelin, exactement ce
qu'un outil de surveillance ne doit pas produire.

**Ce qui reste vrai.** Le mécanisme correct existe — assistant privilégié
installé par `SMJobBless`, ou service XPC — mais il exige une identité de
signature réelle, que ce projet n'a pas : le bundle est signé ad hoc (§10). Les
capteurs sortent donc du jalon 2 et forment une étape à part entière, à concevoir
quand la question de la signature sera posée. En attendant, `sensors.available`
reste `false` et les trois valeurs nulles — le comportement déjà prévu par §4.2.
L'essai jetable annoncé ici « avant toute autre tâche du jalon 2 » n'a pas lieu
d'être : la question qu'il devait trancher l'a été par la contrainte de §7.
