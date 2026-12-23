# Thèmes, étape 2 : Espace disque, Explorateur, Applications — conception

**Date** : 23 décembre 2026
**État** : relue (contrôle du constructeur), en attente d'approbation
**Précède** : `2026-12-22-themes-etape1-design.md` (fondations, enveloppes, Surveillance)
**Maquettes** : `.superpowers/brainstorm/85291-1797979779/content/etape2-onglets.html`
(trois onglets × trois thèmes, telles que montrées à l'utilisateur)

## 1. Intention

L'étape 1 a donné trois thèmes complets à l'enveloppe et à la Surveillance ;
les trois autres onglets ne prennent encore que le fond et l'accent du thème.
L'utilisateur a validé les maquettes des trois onglets dans les trois thèmes
(« garde les 3 ») et veut que **Cartes sombres** devienne le thème par défaut au
premier lancement (il va avec son logo bleu nuit et vert menthe).

## 2. Objectifs, non-objectifs, anti-objectifs

**Objectifs**
- Espace disque, Explorateur et Applications mis en page dans chaque thème,
  d'après les maquettes, y compris la feuille « node_modules » et le bilan de
  désinstallation.
- Thème par défaut : Cartes sombres (accent Indigo).

**Non-objectifs**
- Aucun changement de ce qui est mesuré, nettoyé, analysé ou désinstallé :
  les modèles (`EspaceDisqueModele`, `ExplorateurModele`,
  `DesinstallationModele`), leurs règles et leurs textes restent tels quels.
- Pas de nouvelle action, pas de nouvelle donnée.

**Anti-objectifs**
- Une information, un état ou une action d'aujourd'hui qui disparaît dans un
  thème (l'inventaire complet est en annexe A).
- Une confirmation destructrice qui change de texte, de bouton ou d'ordre, ou
  qui devient moins claire sur ce qui part et ce qui reste.
- Une mesure absente, refusée ou partielle montrée comme une taille, un zéro
  ou une barre (règles de l'étape 1 : « — », « -- » en Console néon,
  « ≥ X » pour un minimum, jamais d'échelle trompeuse).
- Perdre les gains de performance (spec performance et étape 1 §5.7).

## 3. Approches

| | Approche | Gain | Coût |
|---|---|---|---|
| **a** ✅ | Même recette que l'étape 1 : présentation testée par onglet dans `MonitorApp`, une vue conteneur par onglet qui pose les dialogues et choisit la vue du thème, une vue par thème | règles, textes et confirmations écrits une fois | neuf vues de thème |
| b | Une vue par onglet, habillée par le thème | moins de code | contraire au choix « trois mises en page complètes » de l'étape 1 |

Choix : **a** (décision de l'utilisateur à l'étape 1, reconduite).

## 4. Conception

### 4.1 Tronc commun par onglet (dans `MonitorApp`, testé)

Pour chaque onglet, une présentation pure, calculée à partir du modèle, rend
ce qu'un thème affiche, déjà mis en forme, avec les textes actuels **mot pour
mot** :

- **Espace disque** : en-tête du volume (nom, occupé, libre, total, fraction
  d'occupation optionnelle, « Espace du volume inconnu », note de volume),
  total récupérable repéré (somme des `recuperable` connus, avec « ≥ » si une
  partie est inconnue, absent si aucun n'est connu), et une ligne par
  emplacement : libellé, explication, message du dernier nettoyage (et s'il
  est un succès ou un échec), texte de taille selon l'état de mesure,
  récupérable, « une partie seulement », risque (sûr / à vérifier / lecture
  seule), fraction de barre **relative au plus gros emplacement mesuré**
  (absente si l'emplacement n'est pas mesuré en octets), et l'action
  proposée (Afficher, Réglages…, aucune, en cours, Nettoyer actif ou non).
- **Explorateur** : phase (accueil, en cours avec avancement, arrêtée,
  terminée), fil d'Ariane, libellé du bouton node_modules, et une ligne par
  enfant : genre, nom, texte de taille selon l'état (y compris « ≥ X »,
  « incomplet », nuage, refus, non mesuré), fraction de barre relative au plus
  gros enfant **mesuré** (absente sinon), navigable ou non, reconnaissance,
  message ; et pour la sélection : nom, taille, politique (Corbeille, géré par
  Espace disque, ou affichage seul avec sa raison).
- **Applications** : lignes de la liste (nom, version ou « identifiant
  illisible », dossier parent si plusieurs copies, texte de taille), détail
  (en-tête, avertissement « autre copie », sections Votre compte / Système /
  Emplacements illisibles, étiquettes service / lien / à vérifier, tailles),
  récapitulatif du pied, et bilan (titre, messages, échecs).

La barre relative est autorisée ici, contrairement aux jauges de la
Surveillance : elle compare des emplacements entre eux, c'est le sens même de
la liste, et la taille exacte est toujours écrite à côté. *Appel du
concepteur*, fidèle aux maquettes et à la barre actuelle de l'Explorateur.

### 4.1.1 Appels du concepteur (après le contrôle du constructeur)

- **« Récupérable repéré »** (en-tête d'Espace disque) : somme des seules
  quantités **connues exactement** — le contenu d'une entrée « supprimer le
  contenu » mesurée en octets et non partielle (c'est ce qui partira), et le
  `recuperable` mesuré à blanc des outils qui en ont un (simulateurs,
  Docker). Les entrées « afficher dans le Finder » et en lecture seule n'y
  entrent pas (elles ne libèrent rien). Si une entrée nettoyable n'a pas de
  quantité connue (partielle, outil sans mesure à blanc, refus, illisible),
  le total s'écrit « au moins X ». Tant qu'une entrée est en mesure : squelette,
  pas de chiffre provisoire. Si rien n'est connu : pas de total.
- **Ajouts en lecture seule aux modèles, autorisés** s'ils ne changent aucun
  comportement : le statut du dernier nettoyage d'une ligne (succès, échec,
  succès partiel) posé là où le message est construit, et la date de la
  dernière mesure complète d'Espace disque, affichée comme une heure (« mesuré à 14 h 32 ») : un âge relatif demanderait une horloge, interdite au repos (§4.6), ou deviendrait faux (décision de la revue finale). Tests à
  l'appui.
- **Feuille node_modules, bilan de désinstallation, états vides** (accueil de
  l'Explorateur, « Choisissez une application. ») : dans le style de chaque
  thème, avec ses briques et sa palette. La feuille reste **une seule** vue
  posée par le conteneur, habillée par la palette du thème courant (une
  feuille modale n'a pas besoin de trois mises en page) ; le bilan et les
  états vides font partie de chaque vue de thème.
- **Base** : l'étape 2 part de `feature/actions-privileges` une fois le logo
  (écran de lancement, marque) fusionné.

### 4.2 Conteneur par onglet (dans `MonitorMac`)

`EspaceDisqueView`, `ExplorateurView` et `ApplicationsView` deviennent des
conteneurs, comme `SurveillanceView` : ils observent leur modèle, construisent
la présentation, posent **une seule fois** les confirmations, la feuille
node_modules et ses confirmations, et choisissent la vue du thème. Les textes
des dialogues sont repris mot pour mot de l'existant. Les états de vue
durables (sélection de l'Explorateur, filtre et confirmation d'Applications,
« a mesuré » d'Espace disque) vivent dans le conteneur, au-dessus du thème :
changer de thème ne les perd pas et ne relance aucun travail.

### 4.3 Mise en page de chaque thème (d'après les maquettes)

- **Cartes sombres** : cartes translucides ; Espace disque avec un anneau
  d'occupation et le récupérable en tête ; Explorateur avec un panneau de
  sélection à droite ; Applications en deux colonnes de cartes.
- **Clair épuré** : cartes blanches ombrées ; barre d'occupation en tête
  d'Espace disque ; Explorateur avec une carte d'avancement pendant l'analyse
  et la sélection en bas ; Applications en deux cartes.
- **Console néon** : tableaux en chasse fixe, jauge en caractères pour le
  volume, Explorateur façon `du` avec curseur pendant l'analyse, cases
  `[x]` / `[ ]` pour les traces.

Toutes les listes sont dessinées en SwiftUI (`ScrollView` + `LazyVStack`), pas
de `List`, `Table`, `Picker` segmenté ni `.toolbar` (étape 1 §5.7). Les
lignes restent cliquables, sélectionnables au clavier dans l'Explorateur et
la liste d'Applications (flèches haut/bas, Entrée pour ouvrir un dossier),
accessibles (VoiceOver lit chaque ligne d'un bloc).

### 4.4 Chargements et animations

Mêmes règles que l'étape 1 : squelettes du thème pour « pas encore mesuré »
(Espace disque), « Lecture des applications… », « Recherche des traces… » ;
curseur en Console néon pendant l'analyse ; barres qui glissent vers leur
nouvelle valeur par Core Animation ; rien de continu fenêtre cachée, onglet
masqué ou « Réduire les animations ».

### 4.5 Thème par défaut

`Theme.parDefaut` devient `.cartesSombres` ; les tests qui supposaient Clair
épuré sont mis à jour. Un utilisateur qui a déjà choisi un thème le garde.

### 4.6 Performance (critère d'acceptation)

Pendant une analyse de l'Explorateur, l'onglet affiché ne coûte pas plus que
l'actuel : temps CPU total de l'app sur une analyse complète du dossier
personnel, onglet Explorateur visible, marge de 10 % pour le bruit, mesuré
**avant tout changement** (référence, vue actuelle) puis dans chacun des trois
thèmes. Le script `mesure-perf.sh` reçoit un mode pour cette mesure. Au repos, chaque
onglet dans chaque thème ne fait aucun travail périodique. La Surveillance
garde son critère de l'étape 1.

**Mesures** (23 décembre 2026, `scripts/mesure-perf.sh --explorateur`, une
analyse complète chacune, fenêtre visible du début à la fin, lancées dans cet
ordre) :

| Binaire | Thème | CPU total | Durée |
|---|---|---|---|
| référence (`88020fb`) | Cartes sombres | 1 830,14 s | 2 252 s |
| étape 2 | Cartes sombres | 902,97 s | 1 255 s |
| étape 2 | Clair épuré | 1 300,97 s | 1 735 s |
| étape 2 | Console néon | 1 312,06 s | 1 748 s |

Les trois thèmes passent le critère (≤ 2 013 s). Réserve : une seule mesure
par binaire, et la référence a tourné la première, avant que le disque soit
en cache ; l'écart avec la référence n'est donc pas un gain établi, et celui
entre Cartes sombres et les deux autres thèmes (+44 %) peut être du bruit.
Une nouvelle mesure de la référence, lancée en dernier, trancherait : si elle
tombait sous 1 190 s, Clair épuré et Console néon dépasseraient la marge.

## 5. Contraintes

Celles de l'étape 1 (§6) : macOS 13, Swift 6, aucune dépendance, français à
l'écran, commentaires sans accents, tests existants verts, fichiers de tests
de l'utilisateur intouchés.

## 6. Laissé à l'implémenteur

Valeurs exactes des couleurs, rayons et espacements dans l'esprit des
maquettes ; découpage en fichiers ; forme des squelettes.

## Annexe A — Inventaire à conserver

La référence de ce qui doit survivre dans chaque thème (textes, états,
actions, confirmations, feuille node_modules, bilan) est le code des trois
vues au commit `8278fc8` : `app/Sources/MonitorMac/EspaceDisqueView.swift`,
`ExplorateurView.swift`, `ApplicationsView.swift`, et les textes de leurs
modèles dans `app/Sources/MonitorApp/`. Chaque tâche de thème se vérifie
contre cette référence (`git show 8278fc8:<fichier>`).
