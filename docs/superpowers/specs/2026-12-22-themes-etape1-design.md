# Thèmes, étape 1 : fondations et Surveillance — conception

**Date** : 22 décembre 2026
**État** : relue (contrôle du constructeur), en attente d'approbation
**Maquettes** : `.superpowers/brainstorm/85291-1797979779/content/directions.html`
(A, B et C, telles que montrées à l'utilisateur)
**Précède** : `2026-12-22-themes-etape2-design.md` (les trois autres onglets, à écrire)

## 1. Intention

L'utilisateur veut une interface « encore plus belle », de style **tableau de
bord moderne**, avec des animations de chargement et un changement de thème.
On lui a montré trois maquettes de l'écran Surveillance :

- **A — Cartes sombres** : barre latérale, cartes translucides sur fond bleu
  nuit, jauges en anneaux à dégradé, grande courbe, barres de processus.
- **B — Clair épuré** : esprit des apps Apple récentes, cartes blanches ombrées,
  grands chiffres, pastilles de détail, onglets en haut dans une capsule.
- **C — Console néon** : fond noir, vert néon, chasse fixe, curseur clignotant,
  courbe à lueur, tableau dense.

Ses décisions :

- **garder les trois**, comme thèmes au choix dans les Réglages ;
- **trois mises en page complètes** (choix 2), pas une disposition commune
  habillée trois fois : chaque thème garde sa navigation et sa disposition ;
- **approche a** : un tronc commun (données mises en forme, règles
  d'honnêteté, actions) et un jeu de vues par thème ;
- **deux étapes** : celle-ci (fondations, navigation, Surveillance,
  chargements), puis les trois autres onglets.

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Trois thèmes complets pour l'enveloppe de la fenêtre et l'onglet Surveillance.
- Un choix de thème dans les Réglages (⌘,), mémorisé, appliqué sans redémarrer.
- Des animations : chargements, arrivée des valeurs, changement d'onglet et de
  thème.

**Non-objectifs (étape 1)**
- Refaire Espace disque, Explorateur et Applications : ils gardent leurs vues
  actuelles, posées dans l'enveloppe du thème (§5.8).
- Tout changement de ce qui est mesuré, des cadences ou des actions.

**Anti-objectifs**
- Une mesure absente montrée comme une valeur (zéro, anneau vide, barre à
  plat) dans un thème, même pour faire joli.
- Un thème où une information ou une action de la Surveillance actuelle a
  disparu.
- Perdre les gains de performance du chantier précédent
  (`2026-12-22-performance-design.md`) : une animation qui tourne fenêtre
  cachée, ou un contrôle qui refait fuir les registres de suivi de SwiftUI.

## 3. Approches (pour mémoire)

| | Approche | Gain | Coût |
|---|---|---|---|
| **a** ✅ | Tronc commun + trois jeux de vues | règles et actions écrites une fois | un peu plus de structure au départ |
| b | Vues uniques avec des branches par thème | moins de fichiers au début | illisible dès la troisième mise en page |
| c | Trois apps | aucune | tout dupliqué, règles de sécurité comprises |

## 4. Les thèmes

| Thème | Nom affiché | Variante réglable | Navigation |
|---|---|---|---|
| A | Cartes sombres | accent : Indigo (défaut), Violet, Cyan | barre latérale |
| B | Clair épuré | apparence : Auto (défaut), Clair, Sombre | onglets en capsule en haut |
| C | Console néon | couleur : Vert (défaut), Ambre, Bleu | rangée d'onglets en chasse fixe en haut |

- A est toujours sombre, quelle que soit l'apparence du système ; C aussi.
  B suit le système en Auto. *Appel du concepteur*, fidèle aux maquettes.
- Thème par défaut au premier lancement : **B, Auto** — le plus proche de
  l'app actuelle. *Appel du concepteur.*
- Chaque thème définit ses couleurs (fond, surfaces, texte, secondaire,
  accent, et les quatre niveaux : normal, attention, tendu, critique), sa
  typographie (C : chasse fixe partout ; A et B : police système, chiffres à
  chasse fixe) et ses effets (A : translucidité et dégradés ; C : lueur).
- Les niveaux de couleur gardent leur sens d'un thème à l'autre : vert ou
  neutre = sain, jaune/orange = tendu, rouge = surcharge. Le texte reste
  lisible (contraste WCAG AA, 4,5:1, pour le texte courant).

## 5. Conception

### 5.1 Réglages

- Une scène `Settings` (menu Monitor Mac > Réglages…, ⌘,) avec une page
  **Apparence** : les trois thèmes en vignettes cliquables, puis la variante du
  thème choisi.
- Mémorisés avec `@AppStorage` (`theme`, `variante.cartesSombres`,
  `variante.clairEpure`, `variante.consoleNeon`) : chaque thème garde sa
  variante quand on en change.
- Le changement s'applique tout de suite à la fenêtre principale, avec un
  fondu (§5.6). Une valeur illisible ou inconnue au lancement retombe sur le
  défaut. Changer de thème garde l'onglet affiché, le tri choisi et toute
  action en cours (l'état durable vit hors des vues de thème).
- **Fermer la fenêtre principale termine toujours l'app**, même si les
  Réglages sont ouverts : une app sans fenêtre de surveillance qui continue de
  lancer `ps` est le mode de défaillance fondateur du projet (revue finale,
  C2). *Appel du concepteur.*

### 5.2 Le tronc commun

Écrit une seule fois, dans `MonitorApp` (testable sans interface) :

- **`PresentationSurveillance`** : à partir du `Snapshot`, des cinq
  historiques et de l'heure courante, rend tout ce qu'un thème affiche, déjà
  mis en forme :
  - le verdict (libellé, niveau) et les diagnostics (code, message, niveau) ;
  - cinq jauges (CPU, Charge, Mémoire, Swap, Bridage) : titre, texte de la
    valeur (`"42 %"` ou `"—"`), fraction 0…1 **optionnelle** (absente si la
    mesure l'est), détail (`usr 30 · sys 12`, `3 700 / 16 384 Mo`, cause du
    bridage…), niveau, et historique (avec ses trous) sur son échelle fixe ;
  - la phrase sur le swap ;
  - les dix processus du classement choisi (mêmes règles de tri
    qu'aujourd'hui), chacun avec ses textes et ses drapeaux (protégé, non
    possédé, coupable, arrêtable) ;
  - l'âge de la liste et ses quatre états, et le bandeau `ps` illisible ;
  - le bandeau « Dernière mesure en échec ».
  Les textes sont repris de l'existant (`GaugesView`, `DiagnosticView`,
  `ProcessListView`, `SurveillanceView`) et ses tests portent les règles
  d'honnêteté actuelles.
- **Les actions** restent dans des composants partagés, posés tels quels
  par chaque thème : la confirmation et l'arrêt d'un processus (et ses
  messages), la confirmation et la purge de mémoire (et ses messages).
  Un thème choisit le bouton qui les déclenche, pas leur logique ni leurs
  textes.

### 5.2.1 Niveau et échelle des jauges (appels du concepteur)

- **Le niveau d'une jauge vient des règles existantes, jamais de nouveaux
  seuils** : une jauge rouge sous un verdict « SAIN » serait une contradiction
  à l'écran. Mémoire, Charge et Swap prennent le niveau du diagnostic de
  `Scoring` qui les concerne (absent = normal) ; Bridage prend son
  `ThrottleLevel`. Le CPU n'a pas de seuil aujourd'hui : sa jauge reste
  neutre (couleur d'accent), quelle que soit sa valeur.
- **Échelles fixes**, les mêmes que les courbes d'aujourd'hui : CPU, Mémoire,
  Swap (pourcentage du swap alloué) et Bridage sur 100, Charge sur 200 (un
  anneau à moitié plein à 100 %). Une valeur au-delà remplit l'anneau, et le
  texte dit la vraie valeur.
- **Barres des processus (A)** : CPU sur 100 % (au-delà, barre pleine, le
  texte dit la vraie valeur), Mémoire sur la mémoire totale du Mac. Le Score
  n'a pas de borne : trié par score, la barre montre le CPU. Jamais une
  échelle relative au premier de la liste.

### 5.3 L'enveloppe de chaque thème

La fenêtre garde son fonctionnement actuel (fenêtre unique, 900 × 640 au
minimum, onglets créés à leur première ouverture puis gardés vivants, pause
de la Surveillance quand elle n'est pas visible).

- **A** : barre latérale de 150 pt environ, logo, les quatre onglets avec
  leurs symboles, l'onglet actif sur un dégradé d'accent ; en bas, le nom du
  thème (cliquer ouvre les Réglages).
- **B** : capsule d'onglets centrée en haut, l'onglet actif en carte blanche
  ombrée.
- **C** : rangée d'onglets en majuscules et chasse fixe, l'actif en aplat de
  la couleur du thème.

Toutes dessinées en SwiftUI (pas de `Picker`, `Table` ni `.toolbar`, cf.
§5.7). Le clavier : ⌘1 à ⌘4 changent d'onglet dans les trois thèmes.

### 5.4 La Surveillance de chaque thème

Chaque thème montre **tout** ce que liste §5.2, dans sa disposition :

- **A** : bandeau de verdict en dégradé de son niveau, diagnostics dessous ;
  cinq cartes à anneau (valeur au centre, détail dessous) ; une grande carte
  de courbe avec un sélecteur de mesure (CPU par défaut) ; la liste des
  processus avec une barre par ligne pour la mesure du tri ; « Libérer la
  mémoire » en bouton d'accent.
- **B** : bandeau de verdict en pastille colorée ; cinq cartes à grand
  chiffre, pastille de détail et petite courbe ; liste des processus en carte
  blanche, colonnes alignées.
- **C** : ligne de verdict façon console (`[!] TENDU — …`), avec curseur
  clignotant ; cinq cellules ; une grande courbe à lueur pour la mesure
  choisie ; tableau dense PID / NOM / CPU / MÉM / SCORE.

Une mesure absente s'affiche « — » : anneau sans arc (A), chiffre remplacé
(B), cellule `--` (C). Jamais d'arc, de barre ou de courbe à zéro.

### 5.5 Chargements

- **Première mesure** (avant le premier instantané) : le squelette de l'écran
  du thème, aux bonnes places, avec un effet propre au thème — reflet qui
  glisse (A), gris qui pulse (B), « mesure en cours… » avec curseur (C) —
  et la phrase « Première mesure… ».
- **Première liste de processus** (les 3 à 9 s nécessaires à deux passages de
  `ps`) : squelette des lignes, avec le texte d'âge actuel.
- **Actions en cours** (arrêt d'un processus, purge) : indicateur dans le
  style du thème à côté du bouton, comme aujourd'hui.

### 5.6 Animations

- Arrivée d'une valeur : l'anneau, la barre ou la courbe glisse vers la
  nouvelle valeur (0,4 s, sans rebond).
- Changement d'onglet : fondu et léger glissement (0,2 s). Changement de
  thème : fondu (0,3 s).
- Courbes : tracé progressif à la première apparition seulement.
- **« Réduire les animations »** de macOS : plus aucun mouvement ; les
  changements sont instantanés, les chargements restent des squelettes fixes.
- **Animations continues** (reflet, pulsation, curseur) : seulement pendant un
  chargement, et le curseur de C ; toutes arrêtées quand la fenêtre n'est pas
  visible ou que l'onglet n'est pas affiché.

### 5.7 Performance (critère d'acceptation)

- Pas de contrôle AppKit mis à jour à chaque tour dans l'écran Surveillance ni
  dans l'enveloppe : pas de `Picker` segmenté, `Table`, `TabView` ni
  `.toolbar` (le chantier performance les a mesurés comme fuyants sur
  macOS 26). Les sélecteurs (tri, mesure de la courbe, onglets) sont dessinés
  en SwiftUI.
- Mesuré pour chacun des trois thèmes, Surveillance visible, 5 minutes après
  une minute de chauffe : CPU de l'app ≤ 4,5 % et **aucune croissance** des
  registres `ObservationRegistrar` dans `heap`.
- Protocole (celui de la référence de 3,3 %) : binaire `swift build -c
  release --product MonitorMac` lancé seul, fenêtre au premier plan ; CPU par
  différence du temps CPU cumulé (`ps -o time=`) sur 300 s ; `heap <pid>` à
  60 s et à 360 s, compte des `_DictionaryStorage<…ObservationRegistrar…>`.
  Le Mac de référence est sur batterie, processeur bridé à 20 %. Le script
  est ajouté au dépôt (`app/scripts/mesure-perf.sh`), avec le thème en
  argument, et la mesure de référence est refaite avec lui avant tout
  changement.
- Résultat (24 décembre 2026, v1.3, Mac Intel i9, alimentation non
  relevée) : cartesSombres CPU 4,8 %, registres 4 → 4, RSS 81 → 86 Mo.
  clairEpure : mesure refusée (fenêtre recouverte). consoleNeon : non
  mesuré. Le critère n'est donc vérifié pour aucun thème ; la mesure a été
  arrêtée à la demande de l'utilisateur.

### 5.8 Les autres onglets à l'étape 1

Espace disque, Explorateur et Applications gardent leurs vues actuelles,
posées dans l'enveloppe du thème, sur son fond et avec sa couleur d'accent.
Leur refonte est l'étape 2.

## 6. Contraintes

- macOS 13 minimum, Swift 6 strict, SwiftPM, aucune dépendance externe.
- Tout texte affiché en français ; commentaires du code en français sans
  accents (convention du dépôt).
- Les tests existants restent verts ; les règles de `PresentationSurveillance`
  ont leurs tests.
- Ne jamais toucher aux deux fichiers de tests que l'utilisateur modifie
  (`SamplerTests.swift`, `ConcordanceTests.swift`).

## 7. Laissé à l'implémenteur

Les valeurs exactes des couleurs, rayons, ombres et espacements dans l'esprit
des maquettes ; le découpage en fichiers ; la forme exacte des squelettes.
