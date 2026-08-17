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
| Moteur | `monitor_mac.sh --json` | réutilise une logique validée par 20 tests ; le script reste utilisable seul |
| Privilèges | à la demande, action par action | l'app est utilisable sans jamais taper de mot de passe |
| Périmètre v1 | courbes, alertes, historique persistant, export | les quatre retenus |

## 3. Architecture

```
monitor_mac.sh --json ──► ScriptSource ──► Sampler ──┬──► Vues SwiftUI
   (logique validée)       (Codable)      (timer 2s) ├──► HistoryStore ──► disque
                                                      └──► AlertEngine ──► notifications
```

**Règle structurante : l'application ne parse jamais de l'affichage.** Le script
gagne un mode `--json` qui émet les données brutes. Le rendu texte existant reste
intact et indépendant : les deux front-ends consomment la même collecte, aucun ne
dépend de la mise en forme de l'autre.

`ScriptSource` implémente un protocole `MetricsSource`. C'est la seule couche qui
sait qu'un shell existe. Un futur moteur Swift natif serait un second conformant,
sans qu'une ligne d'interface change.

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
| `ScriptSource` | lance `monitor_mac.sh --json`, décode | `MetricsSource` |
| `Sampler` | boucle de rafraîchissement, publie l'état | `MetricsSource` |
| `HistoryStore` | anneau mémoire + persistance disque | `Snapshot` |
| `AlertEngine` | règles de seuil, détection de boucle de crash | `Snapshot` |
| `PrivilegedRunner` | élévation à la demande | — |
| `CrashLoopDetector` | surveille les rapports de crash et `launchctl` | — |

Chaque composant est testable seul : `Sampler` accepte n'importe quel
`MetricsSource`, donc un faux en test ; `AlertEngine` est une fonction pure d'un
`Snapshot` et d'un état antérieur vers une liste d'alertes.

## 6. Interface

Fenêtre unique, quatre zones de haut en bas :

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

**Conséquence pour l'étape 2.** Un `Sampler` à 2 s est hors d'atteinte avec
`ScriptSource`. Trois issues, à trancher avant de construire l'application :
espacer le rafraîchissement à la minute et l'assumer dans l'interface, réduire
la collecte du mode JSON à ce qui est réellement rapide, ou basculer sur le
moteur Swift natif — l'option écartée au moment de la conception, et que cette
mesure remet en jeu. Le protocole `MetricsSource` a justement été prévu pour
que ce basculement ne touche pas l'interface.

**Coût en CPU.** Lancer `top` toutes les 2 secondes se voit — le script apparaît
dans son propre classement. Sur une machine bridée, c'est perceptible. C'est
précisément ce qu'un moteur Swift natif règlerait, et le protocole
`MetricsSource` garde cette porte ouverte sans rien réécrire de l'interface.

## 13. Découpage de l'implémentation

Le périmètre est conséquent pour un seul cycle. Quatre étapes livrables
séparément, chacune vérifiable :

1. **Mode `--json`** — sortie structurée et diagnostics structurés dans le
   script, validés par le self-test. Aucun code Swift. Livrable utile seul :
   `monitor_mac.sh --json` devient scriptable.
2. **Application minimale** — `MetricsSource`, `ScriptSource`, `Sampler`, les
   jauges et la liste de processus, le bundle `.app`. Pas d'alertes, pas
   d'historique disque.
3. **Actions et privilèges** — arrêt de processus, purge mémoire, activation des
   capteurs, `PrivilegedRunner`.
4. **Alertes et historique** — `AlertEngine`, `CrashLoopDetector`,
   `HistoryStore`, export du rapport.

L'ordre n'est pas arbitraire : chaque étape s'appuie sur la précédente, et
l'étape 1 est celle qui doit être juste — tout le reste en dépend.

## 14. Hors périmètre v1

Icône de barre de menus, graphiques historiques longue durée avec zoom, surveillance
de plusieurs machines, moteur Swift natif, distribution signée et notariée.

## 15. Livrables

```
monitor_mac/
├── monitor_mac.sh                  (+ mode --json, diagnostics structurés)
├── app/
│   ├── Package.swift
│   ├── make_app.sh
│   ├── Sources/MonitorMac/
│   │   ├── main.swift
│   │   ├── Model/    Snapshot, MetricsSource, ScriptSource
│   │   ├── Engine/   Sampler, HistoryStore, AlertEngine,
│   │   │             CrashLoopDetector, PrivilegedRunner
│   │   └── Views/    GaugesView, ProcessListView, DiagnosticView,
│   │                 ToolbarView, SettingsView
│   └── Tests/MonitorMacTests/
└── docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md
```
