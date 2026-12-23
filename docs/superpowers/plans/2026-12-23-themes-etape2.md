# Thèmes, étape 2 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Espace disque, Explorateur et Applications mis en page dans les trois thèmes, et Cartes sombres comme thème par défaut.

**Architecture:** Comme l'étape 1 : une présentation pure et testée par onglet dans `MonitorApp` (`MonitorApp/<Onglet>/Presentation<Onglet>.swift`), un conteneur par onglet dans `MonitorMac` (les vues actuelles, réécrites) qui observe le modèle, pose une seule fois les dialogues et la feuille, garde les états durables, et choisit une vue par thème (`MonitorMac/<Onglet>/<Onglet>{Cartes,Clair,Console}.swift`).

**Tech Stack:** Swift 6 strict, SwiftUI, macOS 13, SwiftPM, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-23-themes-etape2-design.md` (et l'étape 1, `2026-12-22-themes-etape1-design.md`, dont les règles s'appliquent).

## Global Constraints

- macOS 13 minimum, Swift 6 strict, aucune dépendance externe.
- Textes affichés en français, repris **mot pour mot** de la référence : les vues au commit `8278fc8` (`git show 8278fc8:app/Sources/MonitorMac/EspaceDisqueView.swift`, `ExplorateurView.swift`, `ApplicationsView.swift`) et les modèles. Commentaires du code en français sans accents.
- Ne jamais toucher ni indexer `app/Tests/MonitorAppTests/SamplerTests.swift` et `app/Tests/MonitorCoreTests/ConcordanceTests.swift` ; `git add` fichier par fichier ; trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Aucun changement de comportement des modèles ; seuls les ajouts en lecture seule de la Tâche 2.
- Mesure absente, refusée ou partielle : jamais une taille, un zéro ou une barre (« — », « -- » en Console néon, « ≥ X » pour un minimum, « au moins X » pour le récupérable).
- Listes en `ScrollView` + `LazyVStack` dessinées en SwiftUI : pas de `List`, `Table`, `Picker` segmenté ni `.toolbar` dans les vues d'onglet. Mouvements par Core Animation (briques `Barre`, `Anneau`, `Squelette`, `Curseur` de `Surveillance/Briques.swift`) ; rien de continu fenêtre cachée, onglet masqué ou « Réduire les animations ».
- Tests : `cd app && swift test` ; build : `cd app && swift build -c release --product MonitorMac`.

## Review Focus

1. Une confirmation destructrice (Nettoyer, Mettre à la Corbeille, Tout mettre à la Corbeille, Désinstaller) doit garder titre, boutons et message exacts dans les trois thèmes — tests de présentation pour les messages calculés (Tâches 3 à 5), relecture des conteneurs (Tâches 6 à 8).
2. Changer de thème pendant une analyse, un nettoyage ou une désinstallation : rien ne se relance, rien ne se perd — l'état vit dans le conteneur (Tâches 6 à 8).
3. Récupérable avec une entrée partielle ou inconnue : « au moins X », jamais un total exact — test (Tâche 3).
4. Barre d'un élément non mesuré ou refusé : aucune barre — tests (Tâches 3 et 4).
5. Explorateur au clavier : flèches haut/bas changent la sélection, Entrée ouvre un dossier navigable — relecture (Tâche 7).

---

### Task 1: Thème par défaut et mode de mesure de l'Explorateur

**Files:** Modify `app/Sources/MonitorApp/Apparence/Theme.swift`, `app/Tests/MonitorAppTests/Apparence/ReglagesApparenceTests.swift`, `app/scripts/mesure-perf.sh`.

- [ ] **Test d'abord** : `testVideDonneLesDefauts` attend désormais `theme: .cartesSombres` ; RED, puis `Theme.parDefaut = .cartesSombres` ; GREEN. Un thème déjà enregistré reste lu tel quel (test existant).
- [ ] **Script** : `mesure-perf.sh --explorateur <theme> [binaire]` : lance l'app avec `-theme <theme> -onglet explorateur -analyseAuLancement YES` (arguments à ajouter, lus seulement par l'app lancée ainsi), attend la fin de l'analyse (ligne `analyse: terminee` sur stderr, écrite quand l'argument `-journalAffichage YES` est présent), et imprime `<theme> explorateur CPU total x.xx s  durée y s` ; refuse (code non nul) si l'affichage a été suspendu pendant l'analyse ou si l'analyse ne termine pas en 20 min. Ajoute dans l'app la lecture des deux arguments (onglet initial, analyse au lancement) et la ligne de journal, sans effet sans eux.
- [ ] `swift test` vert ; commit `feat: themes etape 2, cartes sombres par defaut et mesure de l'explorateur`.

### Task 2: Ajouts en lecture seule aux modèles

**Files:** Modify `app/Sources/MonitorApp/EspaceDisque/EspaceDisqueModele.swift` ; Test `app/Tests/MonitorAppTests/EspaceDisque/EspaceDisqueModeleStatutTests.swift` (nouveau).

**Interfaces — Produces:**
- `public enum StatutNettoyage: Equatable, Sendable { case succes, succesPartiel, echec }` et `Ligne.statut: StatutNettoyage?` (nil sans nettoyage), posé là où `message` est construit : `.rendu` et `.renduParDocker` → `.succes` ; `.echec(_, n)` → `.succesPartiel` si `n > 0`, sinon `.echec` ; `.failure` → `.echec` ; remis à nil avec `message`.
- `@Published public private(set) var mesureLe: Date?` : date de fin du dernier `mesurerTout()` complet.

- [ ] **Tests d'abord**, avec les doublures du modèle déjà utilisées par les tests d'Espace disque existants : un nettoyage `.rendu` → `.succes` ; `.echec("x", 0)` → `.echec` ; `.echec("x", 5)` → `.succesPartiel` ; erreur levée → `.echec` ; `mesureLe` nil avant, non nil après `mesurerTout()`. RED, GREEN, suite complète verte.
- [ ] Commit `feat: themes etape 2, statut du nettoyage et date de mesure`.

### Task 3: Présentation d'Espace disque

**Files:** Create `app/Sources/MonitorApp/EspaceDisque/PresentationEspaceDisque.swift` ; Test `app/Tests/MonitorAppTests/EspaceDisque/PresentationEspaceDisqueTests.swift`.

**Interfaces — Produces:** `public struct PresentationEspaceDisque: Equatable, Sendable` construite par `init(lignes: [EspaceDisqueModele.Ligne], volume: EspaceVolume?, noteVolume: String?, mesureLe: Date?, peutNettoyer: (Emplacement.ID) -> Bool, maintenant: Date)`, avec :
- `volume: EnteteVolume` — `nom`, `libre`, `total`, `occupe` (textes), `fraction: Double?` (nil si total inconnu), `inconnu: Bool` (« Espace du volume inconnu »), `note: String?` ;
- `recuperable: TotalRecuperable` — `.aucun`, `.enMesure`, `.exact(String)`, `.auMoins(String)` (règle de spec §4.1.1) ;
- `ageMesure: String?` — « mesuré il y a N min » / « … N s » ;
- `lignes: [LigneEmplacement]` — `id`, `libelle`, `explication`, `message`, `statut`, `taille: TexteTaille` (`.enMesure`, `.octets(String)`, `.absent` « Plus rien à cet emplacement », `.refuse` « Accès refusé par macOS », `.illisible` « Taille inconnue »), `recuperable: String?` (« récupérable : X »), `partiel: Bool` (« une partie seulement »), `risque` (`.sur` « sûr », `.aVerifier` « à vérifier », `.lectureSeule` « lecture seule »), `fractionBarre: Double?` (taille / plus grosse taille mesurée en octets ; nil sinon), `action` (`.afficher`, `.reglages`, `.aucune`, `.enCours`, `.nettoyer(actif: Bool)`) dans l'ordre de priorité de la référence, et `messageConfirmation: String` (message exact du dialogue « Nettoyer « … » ? »).

- [ ] **Tests d'abord** : ordre et textes repris de la référence ; `recuperable` : `.supprimerContenu` mesuré 10 Go + Docker `recuperable` 4 Go → `.exact("14 Go")` (format via le formateur du modèle) ; même chose + une entrée partielle → `.auMoins` ; une entrée encore en mesure → `.enMesure` ; Mail (lecture seule) et une entrée « afficher » ignorées ; rien de connu → `.aucun` ; `fractionBarre` nil pour une ligne refusée ou en mesure, 1 pour la plus grosse ; `messageConfirmation` identique aux trois variantes de la référence. RED, GREEN.
- [ ] Commit `feat: themes etape 2, presentation d'espace disque`.

### Task 4: Présentation de l'Explorateur

**Files:** Create `app/Sources/MonitorApp/Explorateur/PresentationExplorateur.swift` ; Test `.../Explorateur/PresentationExplorateurTests.swift`.

**Interfaces — Produces:** `public struct PresentationExplorateur: Equatable, Sendable`, `init(modele: ExplorateurModele, selection: String?)` (sur le MainActor) avec : `phase` (`.accueil`, `.enCours(avancement: String, fraction: Double?)`, `.arretee`, `.terminee`), `filAriane: [ElementAriane]` (`id`, `nom`, `courant: Bool`, « ~ » pour la racine), `boutonNodeModules: String?` (libellés de la référence), `lignes: [LigneNoeud]` (`id`, `genre`, `nom`, `taille: String` selon la référence — « Mesure en cours… », « Stockage en ligne — non analysé », « ≥ X », « incomplet », « Non mesuré », refus, illisible —, `incomplet: Bool`, `fractionBarre: Double?` sur le plus gros enfant **mesuré**, `navigable`, `reconnaissance: (titre, explication)?`, `message`), `messageDossier: String?`, et `selection: SelectionExplorateur?` (`nom`, `taille`, `politique` : `.corbeille`, `.gereParCatalogue`, `.afficherSeulement(raison: String)`, `titreConfirmation`).

- [ ] **Tests d'abord** (doublure de parcours des tests existants de l'Explorateur) : enfant en mesure → pas de barre ; enfant à minimum → « ≥ X » ; plus gros enfant mesuré → barre 1 ; politique et raison d'un dossier protégé reprises de `PolitiqueExplorateur` ; libellés du bouton node_modules (avec et sans partiels) ; `titreConfirmation` exact. RED, GREEN.
- [ ] Commit `feat: themes etape 2, presentation de l'explorateur`.

### Task 5: Présentation d'Applications

**Files:** Create `app/Sources/MonitorApp/Desinstallation/PresentationApplications.swift` ; Test `.../Desinstallation/PresentationApplicationsTests.swift`.

**Interfaces — Produces:** `public struct PresentationApplications: Equatable, Sendable`, `init(modele: DesinstallationModele, filtre: String)` avec : `lignes: [LigneApplication]` (`id`, `nom`, `sousTitre` version ou « identifiant illisible », `dossierParent: String?`, `attenue: Bool`, `taille: String`), `chargement: Bool`, `detail: DetailApplication?` (en-tête, `rechercheEnCours`, `avertissementAutreCopie: String?`, `sansTrace: String?`, sections `compte`, `systeme` de `LigneTrace` — `id`, `chemin`, `cheminComplet`, `coche`, `service`, `lien`, `aVerifier: String?`, `taille` —, `illisibles: [(chemin, raison)]`, `boutonAccesComplet: Bool`, `recapitulatif: String?`, `peutDesinstaller: Bool`, `titreConfirmation`, `messageConfirmation`), `enCours: Bool`, `bilan: BilanPresente?` (`titre`, `messages`, `echecs: [(chemin, raison)]`).

- [ ] **Tests d'abord** (doublures des tests existants de la désinstallation) : filtre ; ligne sans identifiant atténuée ; récapitulatif « N éléments, [au moins ]X » ; `messageConfirmation` exact avec la liste des chemins système cochés ; titres du bilan (« Désinstallation annulée », « « X » a été désinstallée. », « Désinstallation incomplète »). RED, GREEN.
- [ ] Commit `feat: themes etape 2, presentation des applications`.

### Task 6: Espace disque dans les trois thèmes

**Files:** Modify `app/Sources/MonitorMac/EspaceDisqueView.swift` (conteneur) ; Create `app/Sources/MonitorMac/EspaceDisque/EspaceDisque{Cartes,Clair,Console}.swift`.

Conteneur : observe le modèle, garde `aMesure` et la cible de confirmation, construit `PresentationEspaceDisque(… maintenant: Date())`, pose le `confirmationDialog` « Nettoyer « … » ? » (texte de la présentation), lance `mesurerTout()` une fois, choisit la vue du thème. Vues (maquettes, onglet Espace disque) : A anneau d'occupation et récupérable en tête, lignes en carte avec barre `Barre` ; B barre d'occupation, lignes en carte blanche ; C jauge en caractères et tableau EMPLACEMENT / RISQUE / TAILLE / RÉCUP. ; squelettes du thème pour « en mesure » ; message de nettoyage coloré selon `statut`.

- [ ] Build sans avertissement, `swift test` vert, `grep -n "List(\|Table(\|toolbar\|pickerStyle(.segmented)"` vide sur ces fichiers ; capture des trois thèmes si l'écran le permet.
- [ ] Commit `feat: themes etape 2, espace disque`.

### Task 7: Explorateur dans les trois thèmes

**Files:** Modify `app/Sources/MonitorMac/ExplorateurView.swift` (conteneur et feuille) ; Create `app/Sources/MonitorMac/Explorateur/Explorateur{Cartes,Clair,Console}.swift`.

Conteneur : observe le modèle, garde la sélection, les cibles de confirmation et l'ouverture de la feuille ; pose la confirmation Corbeille et la feuille node_modules (une seule vue, habillée par la palette du thème, avec ses deux confirmations), textes de la référence ; clavier : flèches haut/bas et Entrée. Vues (maquettes) : A panneau de sélection à droite ; B carte d'avancement et sélection en bas ; C façon `du` avec curseur pendant l'analyse ; écran d'accueil dans le style de chaque thème.

- [ ] Build, tests, `grep` vide ; capture si possible.
- [ ] Commit `feat: themes etape 2, explorateur`.

### Task 8: Applications dans les trois thèmes

**Files:** Modify `app/Sources/MonitorMac/ApplicationsView.swift` (conteneur) ; Create `app/Sources/MonitorMac/Applications/Applications{Cartes,Clair,Console}.swift`.

Conteneur : observe le modèle, garde le filtre et la confirmation, appelle `charger()` une fois, pose la confirmation « Désinstaller « … » ? » (textes de la présentation). Vues (maquettes) : liste à gauche avec recherche et relecture, détail à droite avec sections et cases (A cartes, B cartes blanches, C `[x]` / `[ ]`), pied (en cours, bilan dans le style du thème, bouton « Désinstaller… »), « Choisissez une application. ».

- [ ] Build, tests, `grep` vide ; capture si possible.
- [ ] Commit `feat: themes etape 2, applications`.

### Task 9: Mesures et documentation

- [ ] Référence : construire le binaire du **commit de la Tâche 1** (les arguments de mesure y existent, les vues sont encore les anciennes ; `git worktree add` temporaire hors du dépôt) et lancer `mesure-perf.sh --explorateur cartesSombres <binaire de référence>` ; puis la version finale pour les trois thèmes. Critère : CPU total ≤ référence × 1,10 pour chacun. Fenêtre visible nécessaire (l'utilisateur doit être présent).
- [ ] Résultats dans une section « Résultat » de la spec ; commit `docs: themes etape 2, mesures`.
