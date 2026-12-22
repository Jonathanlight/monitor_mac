# Explorateur de disque — conception (chantier B)

**Date** : 22 décembre 2026
**État** : brouillon, en attente de validation
**Précède** : `2026-12-22-diagnostic-espace-disque-design.md` (chantier A, livré)

## 1. Intention

Le chantier A mesure onze emplacements connus. Il ne voit pas le reste :
un vieux projet de 20 Go sur le Bureau, une machine virtuelle oubliée, des
vidéos dans un coin. Sur cette machine, le dossier personnel occupe environ
840 Go, dont ~190 Go identifiés par A ; plusieurs centaines de gigas restent
sans explication.

L'utilisateur veut un **outil général de ménage** : voir où part la place dans
tout son dossier personnel, descendre dans les dossiers, et se débarrasser de
ce qu'il choisit, à la main.

Ordre des chantiers : A (livré) → **B (ce document)** → C (l'explorateur, en
lecture seule, sert à découvrir de nouveaux emplacements pour le catalogue de A).

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Parcourir tout le dossier personnel une fois, en affichant les résultats au fil
  du parcours, avec sa progression, et pouvoir l'arrêter.
- Présenter une **liste triée par taille** qu'on parcourt : un clic descend d'un
  niveau, un fil d'Ariane remonte.
- Pour chaque élément : **Afficher dans le Finder**, ou **Mettre à la Corbeille**
  après confirmation.
- Repérer les emplacements que le catalogue de A gère déjà et renvoyer vers A
  plutôt que proposer la Corbeille.

**Non-objectifs**
- Rien hors du dossier personnel : ni `/Applications`, ni le système, ni les
  autres volumes. Les applications relèvent du futur chantier de désinstallation.
- Pas de carte en rectangles (treemap) : écartée pour ce chantier, elle pourra
  revenir avec la refonte visuelle.
- Pas de suppression définitive depuis l'explorateur.
- Pas d'historique entre deux lancements : un parcours sert le temps de la session.

**Anti-objectifs**
- Annoncer de l'espace libéré alors qu'un élément mis à la Corbeille occupe
  toujours le disque. L'interface dit « déplacé dans la Corbeille — l'espace sera
  libéré quand vous la viderez » (et la ligne Corbeille de A sert à la vider).
- Afficher 0 pour un dossier que macOS a refusé de lire.
- Figer l'interface ou étouffer les jauges de l'onglet Surveillance pendant un
  parcours de plusieurs minutes.
- Offrir la Corbeille sur un élément dont la perte casserait quelque chose
  d'invisible pour l'utilisateur (voir §5, éléments protégés).

## 3. Approches envisagées

| | Approche | Gain | Coût |
|---|---|---|---|
| **1** ✅ | Un parcours complet au départ, arbre des dossiers gardé en mémoire, résultats publiés au fil de l'eau | descente instantanée ; réutilise le moteur de mesure de A | mémoire de l'arbre (dossiers seulement, §4) ; parcours de plusieurs minutes |
| 2 | Mesure à la demande, niveau par niveau | rien d'inutile mesuré | chaque descente refait un parcours complet du sous-arbre |
| 3 | `du` en sous-processus | rapide en C | analyse de texte, refus TCC mal signalés, deuxième moteur de mesure |

Présentation : **liste triée** (choix de l'utilisateur), pas de carte.
Action : **Corbeille** après confirmation (choix de l'utilisateur).
Approche technique : **1** (appel du concepteur, l'utilisateur a délégué le comment).

## 4. Le parcours

- Racine : `NSHomeDirectory()`.
- Même règles que `MesureurOccupe` (chantier A) : espace **alloué**, fichiers
  réguliers seulement, liens symboliques jamais suivis, échec plus bas dans
  l'arbre noté mais non bloquant.
- L'arbre ne garde que les **dossiers** (chemin relatif, taille, nombre de
  fichiers, enfants, état). Les fichiers ne sont gardés individuellement que
  s'ils pèsent **au moins 100 Mo** ; les autres sont cumulés dans une ligne
  « Autres fichiers (n) » par dossier. Raison : des millions de petits fichiers
  ne servent à rien dans une liste de ménage et coûteraient la mémoire.
- Un dossier dont la lecture est refusée garde l'état `accesRefuse` (affiché
  « Accès refusé par macOS ») ; un autre échec, `illisible`. Les tailles de ses
  parents sont alors des **minimums** et s'affichent « ≥ 12 Go ».
- Les paquets (`.app`, `.photoslibrary`, `.bundle`…) sont mesurés comme des
  dossiers mais présentés comme un seul élément, non navigable, avec l'action
  « Afficher dans le Finder » — on ne range pas l'intérieur d'une bibliothèque
  Photos à la main.
- Publication : la taille des enfants directs de la racine est publiée dès que
  chacun est terminé, puis l'arbre complet à la fin. Progression affichée :
  dossiers de premier niveau terminés / total, et le chemin en cours.
- Exécution hors du fil principal, sur une file dédiée de priorité `.utility`
  (pas sur le pool coopératif de Swift, que `Sampler` utilise), avec contrôle
  d'annulation à chaque entrée lue. Un nouveau parcours annule le précédent.
- Volume de référence : ~840 Go ; durée attendue de l'ordre de quelques minutes.

## 5. Les actions

- **Afficher dans le Finder** : partout.
- **Mettre à la Corbeille** : `FileManager.trashItem(at:resultingItemURL:)`,
  après une confirmation qui nomme l'élément, sa taille, et dit que l'espace ne
  sera libéré qu'en vidant la Corbeille. Après succès, l'élément disparaît de
  l'arbre et sa taille est soustraite de tous ses parents (pas de re-parcours).
  Un échec (fichier verrouillé, droits) s'affiche sur la ligne, l'arbre ne change pas.
- **Éléments protégés** — pas de Corbeille, seulement Afficher :
  - la racine elle-même et ses dossiers standard de premier niveau (`Library`,
    `Desktop`, `Documents`, `Downloads`, `Movies`, `Music`, `Pictures`, `Public`,
    `Applications`) — on peut descendre dedans et jeter leur contenu, pas eux ;
  - tout ce qui est sous `~/Library` à moins de deux niveaux de profondeur
    (`~/Library/X`) — trop de réglages et données d'apps ;
  - les racines exactes des entrées du catalogue de A (§8.1) : étiquette
    « Géré dans Espace disque », bouton qui bascule vers l'onglet A ;
  - les éléments cachés de premier niveau (`~/.ssh`, `~/.config`, …) et les
    bibliothèques système (§8.2, §8.3).
- La Corbeille passe par l'API système, pas par une commande, et ne s'applique
  qu'à un chemin sous la racine du parcours, vérifié au moment de l'action
  (normalisation identique à A).

## 6. Interface

Troisième onglet **Explorateur**, après Surveillance et Espace disque.

```
┌ Explorateur ──────────────────────────────────────────────┐
│ ~ › Library › Developer          ⟳ 41/58 dossiers  [Arrêter]│
│                                                            │
│ ▸ CoreSimulator        ████████████████  70,1 Go  Géré (A) │
│ ▸ Xcode                ██                 6,4 Go  …        │
│   Autres fichiers (12)                   120 Mo            │
│ ▸ Accès refusé : com.apple.foo           —                 │
│                                                            │
│ [Afficher dans le Finder]  [Mettre à la Corbeille]         │
└────────────────────────────────────────────────────────────┘
```

- Avant le premier parcours : un écran vide avec « Analyser mon dossier
  personnel » (le parcours ne démarre pas tout seul : il coûte plusieurs minutes
  de disque).
- Barre de taille proportionnelle au plus gros élément du niveau affiché.
- Sélection d'une ligne puis boutons en bas, ou menu contextuel.
- Pendant le parcours, les lignes pas encore mesurées montrent un indicateur.

## 7. Contraintes

- Swift 6, concurrence stricte, macOS 13 ; conventions du projet (identifiants
  et commentaires en français, sans accents dans les sources).
- Réutiliser `CheminsEspaceDisque` (normalisation, lien symbolique) de A ;
  ne pas dupliquer la classification des erreurs.
- Système de fichiers injecté (racine injectable) : aucun test ne parcourt le
  vrai dossier personnel ni n'envoie de vrai fichier à la Corbeille (la mise à la
  Corbeille passe par un protocole injectable).
- Mémoire de l'arbre bornée par construction (§8.4).
- Pas de `sleep` suivi d'une assertion dans les tests.

## 8. Décisions issues de la relecture

Toutes *appel du concepteur*, à vérifier à la lecture.

### 8.1 « Géré dans Espace disque » : la racine exacte seulement

Seuls les chemins égaux à une racine d'entrée du catalogue de A sont marqués
(`~/.npm`, `~/.cache/uv`, `~/Library/Caches/Homebrew`, `~/Downloads`, `~/.Trash`…),
y compris les entrées qui sont des exclusions d'une autre. Leurs **descendants**
sont des éléments normaux : on peut descendre dans `~/Downloads` et jeter un
fichier précis, c'est le cœur de l'usage. Les **ancêtres** ne sont pas marqués.

### 8.2 Paquets

Le critère est `URLResourceValues.isPackage`. Un paquet est un seul élément, non
navigable. La Corbeille y est **permise** (une machine virtuelle oubliée est
souvent un paquet), sauf pour les bibliothèques gérées par une app d'Apple :
`.photoslibrary`, `.musiclibrary`, `.tvlibrary` → Afficher seulement.

### 8.3 Éléments cachés de premier niveau

Tout élément dont le nom commence par `.` directement sous la racine (`~/.ssh`,
`~/.config`, `~/.aws`, `~/.zshrc`, `~/.docker`…) est protégé : on peut descendre
dedans et jeter leur contenu, pas eux.

### 8.4 Mémoire : seuil de 100 Mo pour les dossiers aussi

Un dossier n'est gardé comme nœud que s'il pèse **au moins 100 Mo** une fois
terminé ; les plus petits sont fondus, avec les petits fichiers, dans une ligne
« Autres éléments (n) » de leur parent, non navigable. L'élagage se fait dès qu'un
dossier est terminé, donc la mémoire ne dépend plus du nombre de dossiers d'un
`node_modules`. La soustraction après Corbeille ne porte que sur des nœuds gardés.

### 8.5 Arrêt, relance, interactions pendant le parcours

- « Arrêter » garde l'arbre partiel, navigable ; les dossiers non terminés et
  leurs parents s'affichent « ≥ X » avec la mention « incomplet ».
- « Analyser à nouveau » remplace l'arbre par un nouveau parcours.
- Pendant un parcours, la Corbeille est **désactivée** (évite de soustraire d'un
  arbre en cours de construction) ; Afficher reste possible.
- Pendant le parcours, un dossier de premier niveau devient navigable dès qu'il
  est terminé ; avant, sa ligne montre l'indicateur de mesure.

### 8.6 Autorisations macOS, nuage, autres volumes

- L'écran d'accueil prévient : macOS peut demander l'accès au Bureau, aux
  Documents et aux Téléchargements ; un bouton ouvre Réglages › Accès complet au
  disque (même lien que l'onglet A). Même limite connue : signature ad hoc,
  autorisation perdue à chaque reconstruction.
- `~/Library/CloudStorage` et `~/Library/Mobile Documents` ne sont pas parcourus :
  ligne « Stockage en ligne — non analysé ». Les fichiers non téléchargés n'y
  occupent rien et leur parcours peut être lent.
- Le parcours ne franchit jamais une frontière de volume (`volumeIdentifierKey`
  différent de celui de la racine) : un disque monté sous la racine est ignoré.

### 8.7 Bascule vers l'onglet A

Le `TabView` reçoit une sélection pilotée. « Géré dans Espace disque » sélectionne
l'onglet A, sans défiler jusqu'à la ligne. Si A n'affiche pas cette entrée (outil
absent), l'onglet A s'ouvre tout de même ; l'étiquette reste informative.

## 9. Laissé à l'implémenteur

Le découpage en types, la structure de données de l'arbre, la cadence exacte de
publication pendant le parcours, la mise en page fine de l'onglet.
