# Diagnostic d'espace disque — conception

**Date** : 22 décembre 2026
**État** : brouillon, en attente de validation

## 1. Intention

Le disque de cette machine est plein à 93 % (844 Go sur 932, 67 Go libres),
alors que la RAM va bien (32 Go, 77 % libres). Le vrai gisement est le disque,
pas la mémoire. Un relevé manuel du 22 décembre 2026 a identifié environ 190 Go
dans une poignée d'emplacements connus, dont 130 à 160 Go récupérables sans
risque :

| Emplacement | Taille mesurée |
|---|---|
| `~/Library/Developer/CoreSimulator` | 70 Go |
| `~/Library/Containers/com.docker.docker` (Docker.raw) | 64 Go |
| `~/.cache/uv` | 27 Go |
| `~/.npm` | 6,3 Go |
| `~/Library/Developer/Xcode/DerivedData` | 6,1 Go |
| `~/Downloads` | 4,6 Go |
| `~/.cache/phpactor`, `github-copilot`, `codex-runtimes`, `puppeteer`, `firebase` | 7,9 Go |
| `~/Library/Logs` | 2,6 Go |
| `~/Library/Caches` (dont Homebrew 2,1 Go) | 2,4 Go |

L'utilisateur veut un **outil général de ménage** dans Monitor Mac : voir où
partent les gigas, comprendre ce que c'est, et récupérer l'espace d'un clic,
sans risque de casser quelque chose.

C'est le premier de trois chantiers d'espace, dans cet ordre :
**A** (ce document) — catalogue d'emplacements connus ; **B** — explorateur de
disque complet ; **C** — l'explorateur, en lecture seule, sert à découvrir de
nouveaux emplacements à ajouter au catalogue. Viennent ensuite, hors de ce
document : la désinstallation forcée d'applications, la refonte visuelle
(animations, thèmes), les performances de l'app.

> Les chantiers B et C sont livrés. B : l'explorateur de disque, décrit dans
> `docs/superpowers/specs/2026-12-22-explorateur-disque-design.md`. C : le
> catalogue étendu et la reconnaissance des dossiers, décrits dans
> `docs/superpowers/specs/2026-12-22-catalogue-etendu-design.md`.

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Mesurer la place occupée par chaque emplacement du catalogue (§4), dès
  l'ouverture de l'onglet, sans figer l'interface.
- Pour chacun, dire en une phrase ce que c'est et ce que coûte sa suppression
  (« Xcode les recrée au premier lancement », « retéléchargés au prochain
  `uv sync` »…).
- Offrir l'action de nettoyage adaptée à chacun, confirmée, et annoncer après
  coup l'espace **réellement** rendu, mesuré.
- Afficher en tête l'espace libre du volume et son évolution après chaque
  action.

**Non-objectifs**
- Parcourir tout le disque (c'est le chantier B).
- Toucher à quoi que ce soit hors du dossier personnel. Aucune action de ce
  chantier ne demande de mot de passe administrateur.
- Nettoyer la mémoire : `PrivilegedRunner.purge` existe déjà et reste où il est.

**Anti-objectifs** — ce qui ferait de ce chantier un échec même s'il marche :
- Supprimer des données de l'utilisateur qu'il ne peut pas retrouver : volumes
  Docker (ses bases de données), Téléchargements, appareils de simulateur
  encore utilisés.
- Annoncer un espace libéré qui ne l'est pas. Le cas piège : un élément envoyé
  à la Corbeille occupe toujours le disque. Dire « 6 Go libérés » à ce moment-là
  reproduit le mensonge que tout ce projet existe pour éviter.
- Afficher 0 à la place d'une mesure absente (même règle que Ruling 32 pour
  `CacheCleaner`).

## 3. Approches envisagées

| | Approche | Gain | Coût |
|---|---|---|---|
| **A** ✅ | Catalogue fixe d'emplacements connus, chacun avec son explication et son action | rapide, sûr, couvre les 130-160 Go identifiés | ne voit que ce qu'on lui a appris |
| B | Explorateur de tout le dossier personnel (treemap) | trouve tout | scan de plusieurs minutes ; proposer de supprimer n'importe quoi contredit la prudence du projet |
| C | A, puis B en lecture seule pour alimenter A | le meilleur des deux | deux chantiers |

**Choix de l'utilisateur : A d'abord, puis B, puis C.**

## 4. Le catalogue

Chaque entrée a : un identifiant stable, un libellé, un ou plusieurs chemins
mesurés, une explication, une **action** (§5) et un **niveau de risque**
affiché (sûr / à vérifier / lecture seule).

| Entrée | Chemin(s) mesuré(s) | Action | Risque |
|---|---|---|---|
| Simulateurs iOS indisponibles | `~/Library/Developer/CoreSimulator` | outil : `xcrun simctl delete unavailable` | sûr |
| Données dérivées Xcode | `~/Library/Developer/Xcode/DerivedData` | supprimer le contenu | sûr |
| Docker — images et conteneurs inutilisés | `~/Library/Containers/com.docker.docker/Data/vms/0/data` (racine) | outil : `docker system prune -a -f` (**sans** `--volumes`) | à vérifier |
| Cache uv | `~/.cache/uv` | outil : `uv cache prune` | sûr |
| Cache npm | `~/.npm` | outil : `npm cache clean --force` | sûr |
| Cache Homebrew | `~/Library/Caches/Homebrew` | supprimer le contenu (pas `brew cleanup -s`, qui touche `/opt/homebrew/Cellar`, hors du dossier personnel) | sûr |
| Autres caches d'outils | `~/.cache/*` hors `uv` et Hugging Face | supprimer le contenu, par sous-dossier | sûr |
| Caches d'applications | `~/Library/Caches` hors Homebrew | supprimer le contenu (§8.3) | sûr |
| Journaux | `~/Library/Logs` | supprimer le contenu | sûr |
| Corbeille | `~/.Trash` | vider | à vérifier |
| Téléchargements | `~/Downloads` | **aucune** — « Afficher dans le Finder » | lecture seule |

Une entrée dont le chemin n'existe pas, ou dont l'outil n'est pas installé,
n'apparaît pas (rien à récupérer = rien à proposer). Une entrée dont la mesure
a échoué apparaît avec « taille inconnue » et son action désactivée, avec la
raison.

La taille affichée pour Docker est celle du fichier `Docker.raw` sur disque
(fichier creux : on mesure l'espace alloué, pas la taille logique de 112 Go).
L'interface précise que `prune` ne fait pas forcément rétrécir ce fichier
immédiatement, et renvoie vers le réglage de taille de Docker Desktop.

## 5. Les actions

Trois sortes, et pas plus :

1. **Supprimer le contenu** d'un dossier — définitivement, pas vers la
   Corbeille. Raison : envoyer à la Corbeille ne libère rien tant qu'elle n'est
   pas vidée, ce qui rendrait faux le chiffre annoncé. Ne s'applique qu'à des
   caches régénérables, d'où l'absence de filet nécessaire. Réutilise la
   mécanique de `CacheCleaner` (racine injectée, élément par élément, échec
   global si la racine est illisible), généralisée à une racine quelconque du
   catalogue.
2. **Lancer l'outil officiel** — `xcrun`, `docker`, `uv`, `npm`, `brew`. Les
   arguments sont des constantes du catalogue, passés en tableau à `Process`
   (jamais par une coquille), même discipline que la liste blanche de
   `PrivilegedRunner` mais sans élévation. Lancé via `GuardedProcess` avec une
   borne de durée (plusieurs minutes pour Docker et les simulateurs). Une app
   graphique n'hérite pas du `PATH` du terminal : l'exécutable est cherché dans
   une liste fixe de chemins absolus (`/usr/bin`, `/opt/homebrew/bin`,
   `/usr/local/bin`, `~/.local/bin`, `/Applications/Docker.app/...`). Docker
   n'est proposé que si le démon répond.
3. **Afficher dans le Finder** — pour ce qui appartient à l'utilisateur.

Chaque action destructrice passe par une confirmation qui nomme ce qui part,
ce qui reste, et ce que ça coûte (« les simulateurs utilisés restent ; ceux
dont la version d'iOS a disparu sont supprimés »).

Après chaque action, l'entrée est **re-mesurée**, et le message dit l'espace
rendu = avant − après, jamais une estimation. L'espace libre du volume en tête
est relu lui aussi.

## 6. Interface

La fenêtre gagne deux onglets : **Surveillance** (le contenu actuel, inchangé)
et **Espace disque**. Choix de l'implémenteur pour ce chantier ; la refonte
visuelle à venir pourra le redessiner.

```
┌ Espace disque ───────────────────────────────────────────┐
│ Macintosh HD  ███████████████████████████░░  67 Go libres │
│                                                           │
│ Simulateurs iOS indisponibles   70,1 Go  [sûr]  Nettoyer │
│ Docker — inutilisés             64,0 Go  [⚠ ]  Nettoyer  │
│ Cache uv                        27,2 Go  [sûr]  Nettoyer │
│ Cache npm                        6,3 Go  ⟳ mesure…        │
│ …                                                         │
│ Téléchargements                  4,6 Go   Afficher        │
└───────────────────────────────────────────────────────────┘
```

Les entrées sont triées par taille décroissante. Pendant la mesure, chaque
ligne affiche son propre indicateur et se remplit dès que sa mesure revient :
la plus lente (CoreSimulator, plusieurs dizaines de secondes) ne bloque pas
les autres. Un bouton « Mesurer à nouveau » relance le tout.

## 7. Contraintes

- Toute mesure et toute action hors du fil principal ; une mesure annulable si
  l'utilisateur quitte l'onglet ou relance.
- Mesure = espace alloué (`totalFileAllocatedSizeKey`), comme `CacheCleaner`.
- Aucun chemin hors de `NSHomeDirectory()` ; vérifié par un test sur tout le
  catalogue.
- Les liens symboliques ne sont pas suivis, ni à la mesure ni à la suppression.
- Les dépendances dangereuses (système de fichiers, lancement d'outil) sont
  injectées : aucun test ne supprime ni ne lance de vrai outil.
- Swift 6, concurrence stricte, macOS 13, conventions du projet (identifiants
  et commentaires en français).

## 8. Décisions issues de la relecture

Cinq questions soulevées par la relecture avant planification. Toutes sont
tranchées par le concepteur (marquées *appel du concepteur*), à vérifier à la
lecture.

### 8.1 Ce qu'affiche une ligne : l'occupé, et le récupérable quand on le connaît

*Appel du concepteur.* Chaque ligne affiche la **place occupée** par ses
chemins, libellée comme telle. Quand l'action ne récupère qu'une partie,
la ligne le dit, et affiche le récupérable seulement là où il se mesure à blanc
sans effet de bord :

| Entrée | Récupérable affiché | Comment |
|---|---|---|
| Simulateurs indisponibles | oui | `xcrun simctl list devices unavailable -j`, puis mesure du dossier de chaque appareil listé |
| Docker | oui | `docker system df` (colonne *RECLAIMABLE*) |
| Cache Homebrew | oui | `brew cleanup -s -n` (à blanc), somme des fichiers listés |
| Cache uv | non | pas de mode à blanc : la ligne dit « une partie seulement » |
| Suppression de contenu, Corbeille | = occupé | tout part |

Ce qui change le modèle : une entrée porte une mesure de l'occupé (générique,
partagée) et, en option, une **mesure à blanc** qui lui est propre. La
confirmation reprend le récupérable quand il existe, sinon dit « une partie de
X Go ». Annoncer « 70 Go » pour un nettoyage qui en rendra 3 est l'annonce
fausse du §2.

### 8.2 L'espace rendu : sur le chemin, avec Docker en exception

*Appel du concepteur.* La vérité annoncée après une action est **avant − après
sur les chemins de l'entrée**, mesuré. Exception Docker : `Docker.raw` ne
rétrécit pas, on annonce le total que `docker system prune` imprime lui-même
(*Total reclaimed space*), avec la mention « espace rendu à l'intérieur de
Docker ; le fichier sur disque ne rétrécit pas tout de suite ».

L'espace libre du volume en tête utilise
`volumeAvailableCapacityForImportantUsageKey` (ce que le Finder affiche, purgeable
compris). Quand il bouge moins que l'espace rendu annoncé, une note dit pourquoi
(instantanés APFS, espace purgeable) au lieu de laisser croire que le chiffre ment.

### 8.3 `CacheCleaner` et le bouton « Vider les caches »

*Appel du concepteur.* `CacheCleaner` n'est pas modifié : ses Rulings 32 et 35
tiennent. Le catalogue utilise un nouveau composant de suppression générique,
qui accepte des **exclusions** (Homebrew dans `~/Library/Caches`, `uv` dans
`~/.cache`) ; il reprend les règles de `CacheCleaner` (racine injectée, échec
global si la racine est illisible, élément par élément sinon).

Le bouton « Vider les caches » de la barre d'actions est **retiré** : deux
boutons au périmètre recoupé, l'un vidant Homebrew en douce et l'autre non, se
contredisent. La barre garde « Libérer la mémoire ». `CacheCleaner` reste dans
le code, utilisé par le catalogue pour rien de plus — l'implémenteur décide
s'il devient l'implémentation du nouveau composant ou s'il est retiré avec ses
tests, en gardant les comportements qu'ils verrouillent.

### 8.4 Autorisations macOS (TCC)

*Appel du concepteur.* L'app ne **demande pas** l'accès complet au disque au
démarrage. Une entrée dont la lecture est refusée par TCC (Docker, Corbeille,
Téléchargements selon les cas) s'affiche « accès refusé par macOS » — distinct
de « taille inconnue » — avec un bouton qui ouvre Réglages › Confidentialité ›
Accès complet au disque. La Corbeille se vide par `FileManager`, pas par
AppleScript (pas d'autorisation d'automatisation).

Limite connue à documenter : l'app est signée ad hoc (`make_app.sh`), et macOS
lie l'autorisation à l'empreinte du binaire. **Chaque reconstruction fait perdre
l'accès complet au disque** ; il faut le réaccorder.

### 8.5 `~/.cache` : une seule ligne

*Appel du concepteur.* Une seule entrée « Autres caches d'outils »
(`~/.cache`, `uv` exclu), supprimée sous-dossier par sous-dossier. Le
catalogue reste une liste de constantes, et le test « tout chemin sous
`NSHomeDirectory()` » porte sur des constantes. Le détail par sous-dossier
viendra avec l'explorateur (chantier B).

### 8.6 Décisions de la revue finale

*Décision du 22 décembre, revue finale.* Ruling 10 : l'entrée Homebrew supprime
le contenu de `~/Library/Caches/Homebrew` ; `brew cleanup -s` est abandonné car
il supprime d'anciennes versions dans `/opt/homebrew/Cellar` (hors du dossier
personnel, interdit par le §2) et sa simulation les compte. Ruling 11 : la
racine de Docker devient `~/Library/Containers/com.docker.docker/Data/vms/0/data`,
pour qu'un refus TCC touche la racine et affiche « Accès refusé par macOS ».

## 9. Laissé à l'implémenteur

Le découpage en types (catalogue, mesureur, exécuteur d'action), les bornes de
durée exactes par outil, le libellé précis des explications, la mise en page
fine de l'onglet.
