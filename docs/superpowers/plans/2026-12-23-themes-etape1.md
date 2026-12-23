# Thèmes, étape 1 — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Trois thèmes complets (Cartes sombres, Clair épuré, Console néon) pour l'enveloppe de la fenêtre et l'onglet Surveillance, choisis dans les Réglages, avec chargements et animations.

**Architecture:** Un tronc commun testable dans `MonitorApp` (réglages d'apparence, `PresentationSurveillance`, géométrie des courbes, `EtatSurveillance` pour les actions) ; dans `MonitorMac`, des briques partagées (palette, mouvement, anneau, courbe, squelette, sélecteur), puis une enveloppe et une Surveillance par thème. Aucune vue de thème ne contient de logique de mesure ni d'action.

**Tech Stack:** Swift 6 strict, SwiftUI, macOS 13, SwiftPM, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-22-themes-etape1-design.md`

## Global Constraints

- macOS 13 minimum, Swift 6 strict, aucune dépendance externe.
- Textes affichés en français ; commentaires du code en français **sans accents**.
- Ne jamais toucher ni indexer `app/Tests/MonitorAppTests/SamplerTests.swift` et `app/Tests/MonitorCoreTests/ConcordanceTests.swift` (modifications de l'utilisateur) ; `git add` fichier par fichier.
- Une mesure absente s'affiche « — » (« -- » en Console néon) : jamais un zéro, un anneau, une barre ou une courbe à plat à sa place.
- Échelles fixes : CPU, Mémoire, Swap, Bridage sur 100 ; Charge sur 200. Jamais d'échelle relative.
- Pas de `Picker` segmenté, `Table`, `TabView` ni `.toolbar` dans l'enveloppe ni dans la Surveillance (fuites mesurées sur macOS 26).
- Animations : 0,4 s sans rebond pour les valeurs, 0,2 s pour les onglets, 0,3 s pour le thème ; aucune si « Réduire les animations » ; animations continues seulement pendant un chargement (et le curseur de Console néon), arrêtées si la fenêtre n'est pas visible ou l'onglet pas affiché.
- Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Tests : `cd app && swift test` ; build de l'app : `cd app && swift build -c release --product MonitorMac`.

## Review Focus

1. Mesure absente (CPU muet, mémoire muette, bridage illisible) : chaque thème montre le tiret et aucune forme pleine — tests de `PresentationSurveillance` (Tâches 2 et 3), relecture des vues (Tâches 6 à 8).
2. Changer de thème pendant un arrêt de processus ou une purge : la ligne reste verrouillée et le message arrive — test d'`EtatSurveillance` (Tâche 4).
3. Valeur de thème inconnue ou corrompue dans les préférences : retour au défaut sans plantage — test de `ReglagesApparence` (Tâche 1).
4. Tri par mémoire quand la mémoire totale est illisible : pas de barre, pas de division par zéro — test (Tâche 3).
5. Fenêtre cachée pendant le chargement : le reflet, la pulsation et le curseur s'arrêtent — relecture de `Squelette` (Tâche 6) et mesure (Tâche 9).

---

### Task 1: Réglages d'apparence et script de mesure

**Files:**
- Create: `app/Sources/MonitorApp/Apparence/Theme.swift`
- Create: `app/Tests/MonitorAppTests/Apparence/ReglagesApparenceTests.swift`
- Create: `app/scripts/mesure-perf.sh`

**Interfaces:**
- Produces:
  - `public enum Theme: String, CaseIterable, Sendable { case cartesSombres, clairEpure, consoleNeon }`, `var nom: String` (« Cartes sombres », « Clair épuré », « Console néon »), `static let parDefaut = Theme.clairEpure`.
  - `public enum AccentCartes: String, CaseIterable, Sendable { case indigo, violet, cyan }` (noms « Indigo », « Violet », « Cyan », défaut `.indigo`).
  - `public enum ApparenceClair: String, CaseIterable, Sendable { case auto, clair, sombre }` (« Auto », « Clair », « Sombre », défaut `.auto`).
  - `public enum CouleurConsole: String, CaseIterable, Sendable { case vert, ambre, bleu }` (« Vert », « Ambre », « Bleu », défaut `.vert`).
  - Chacun : `var nom: String`, `static let parDefaut`.
  - `public struct ReglagesApparence: Equatable, Sendable { theme, accent, apparence, couleur }` avec `public static let cleTheme = "theme"`, `cleAccent = "variante.cartesSombres"`, `cleApparence = "variante.clairEpure"`, `cleCouleur = "variante.consoleNeon"`, et `public init(lire defaults: UserDefaults)`.

- [ ] **Step 1: Write the failing tests** — sur un `UserDefaults(suiteName:)` neuf, vidé en `tearDown` :
  - `testVideDonneLesDefauts` : `ReglagesApparence(lire: d) == ReglagesApparence(theme: .clairEpure, accent: .indigo, apparence: .auto, couleur: .vert)`.
  - `testLitLesValeursEnregistrees` : `d.set("consoleNeon", forKey: "theme")`, `d.set("ambre", forKey: "variante.consoleNeon")` → `theme == .consoleNeon`, `couleur == .ambre`.
  - `testValeurInconnueRetombeSurLeDefaut` : `d.set("rose", forKey: "theme")`, `d.set(42, forKey: "variante.cartesSombres")` → `.clairEpure`, `.indigo`.
- [ ] **Step 2: Run** `cd app && swift test --filter ReglagesApparenceTests` — Expected: FAIL (types absents).
- [ ] **Step 3: Implement** les types ci-dessus dans `Theme.swift` (lecture par `string(forKey:)` puis `init(rawValue:)`).
- [ ] **Step 4: Run** le même filtre — Expected: PASS.
- [ ] **Step 5: Write `app/scripts/mesure-perf.sh <theme> [binaire]`** : lance le binaire (défaut `.build/release/MonitorMac`) avec `-theme <theme>` (domaine d'arguments de `UserDefaults`), attend 60 s, relève `ps -o time=`, `ps -o rss=` et `heap <pid>`, attend 300 s, relève à nouveau, tue le processus et imprime une ligne : `<theme> CPU x.x %  RSS a->b Mo  registres n1->n2  empreinte f1->f2`, où « registres » est la première colonne de la ligne de `heap` contenant `ObservationRegistrar.(State` et `DictionaryStorage`. Bash, `set -euo pipefail`, aucune dépendance. Commentaire d'en-tête : protocole de la spec §5.7.
- [ ] **Step 6: Mesure de référence** : `swift build -c release --product MonitorMac` puis `app/scripts/mesure-perf.sh clairEpure` sur le code d'avant les thèmes (l'argument n'a pas encore d'effet). Noter la ligne dans le rapport de la tâche : c'est la référence de la Tâche 9.
- [ ] **Step 7: Commit** `feat: themes, reglages d'apparence et script de mesure`.

### Task 2: Niveaux, jauges, verdict et géométrie des courbes

**Files:**
- Create: `app/Sources/MonitorApp/Surveillance/PresentationSurveillance.swift`
- Create: `app/Sources/MonitorApp/Surveillance/GeometrieCourbe.swift`
- Test: `app/Tests/MonitorAppTests/Surveillance/PresentationJaugesTests.swift`, `.../GeometrieCourbeTests.swift`

**Interfaces:**
- Consumes: `Snapshot`, `Diagnostic`, `VerdictLabel`, `ThrottleLevel` (MonitorCore).
- Produces:
  - `public enum Niveau: Int, Comparable, Sendable { case normal, attention, tendu, critique }` ; `init(severite: Int)` borné à 0…3.
  - `public enum MesureJauge: CaseIterable, Sendable { case cpu, charge, memoire, swap, bridage }` ; `var maximum: Double` (100, 200, 100, 100, 100) ; `var titre: String` (« CPU », « CHARGE », « MÉMOIRE », « SWAP », « BRIDAGE »).
  - `public struct Historiques: Equatable, Sendable { cpu, charge, memoire, swap, bridage: [Double?] }` et `subscript(_ m: MesureJauge) -> [Double?]`.
  - `public struct JaugePresentee: Equatable, Sendable { mesure: MesureJauge; titre: String; valeur: String; fraction: Double?; detail: String; niveau: Niveau?; historique: [Double?]; maximum: Double }` — `niveau == nil` signifie neutre.
  - `public struct DiagnosticPresente: Equatable, Sendable, Identifiable { id: String (code); code: String; message: String; niveau: Niveau }`.
  - `public struct PresentationSurveillance: Equatable, Sendable` avec, pour cette tâche : `verdict: VerdictLabel`, `niveauVerdict: Niveau`, `diagnostics: [DiagnosticPresente]`, `jauges: [JaugePresentee]` (5, dans l'ordre de `MesureJauge.allCases`), `noteSwap: String`. Initialiseur complet défini à la Tâche 3 ; cette tâche expose `public static func jauges(snapshot: Snapshot, historiques: Historiques) -> [JaugePresentee]`.
  - `public enum GeometrieCourbe { public static func segments(valeurs: [Double?], maximum: Double, largeur: Double, hauteur: Double) -> [[CGPoint]] }`.

Règles (spec §5.2, §5.2.1) :
- Valeur : `String(format: "%.0f %%", v)`, ou `"—"` si la mesure est absente. Fraction : `min(1, max(0, v / maximum))`, `nil` si absente.
- Détails (repris de `GaugesView`) : CPU `"usr %.0f · sys %.0f"` / `"host_statistics muet"` ; Charge `"%.2f pour %d threads"` (m1, ncpu) / `"getloadavg muet"` ; Mémoire `"\(used) / \(total) Mo"` / `"host_statistics64 muet"` ; Swap `"\(used) Mo actifs"` / `"vm.swapusage muet"` ; Bridage `cause.rawValue` / `"IOPM muet"`.
- Niveaux : CPU `nil` ; Mémoire = sévérité max des diagnostics `mem_critical`, `mem_pressure` ; Charge = `load_saturated`, `load_max` ; Swap = `swap_critical`, `swap_pressure` ; aucun → `.normal` ; mesure absente → `nil`. Bridage : `ThrottleLevel` normal/modere/eleve/critique → normal/attention/tendu/critique, `nil` si absent.
- `noteSwap` : la phrase exacte de `GaugesView` (« SWAP : macOS n'offre aucun moyen supporté… »).
- Géométrie : un `nil` coupe le tracé ; une valeur au-delà du maximum est plafonnée en haut ; `maximum <= 0` ou moins de deux valeurs → `[]` ; x = i × largeur / (n − 1), y = hauteur × (1 − fraction).

- [ ] **Step 1: Write the failing tests**
  - `testMesureAbsenteDonneTiretSansFraction` : snapshot avec `cpu: nil`, `memory: nil`, `throttle.speedLimit: nil` → jauges CPU, MÉMOIRE, BRIDAGE : `valeur == "—"`, `fraction == nil`, `niveau == nil`.
  - `testEchellesFixes` : charge `percent: 100` → `fraction == 0.5` ; charge `250` → `1.0` et `valeur == "250 %"`.
  - `testNiveauVientDesDiagnostics` : mémoire à 95 % avec diagnostic `mem_critical` sévérité 3 → `.critique` ; mémoire à 95 % **sans** diagnostic → `.normal`.
  - `testCPUToujoursNeutre` : `cpu.busy == 99` → `niveau == nil`.
  - `testBridageSuitSonNiveau` : `level: .eleve` → `.tendu`.
  - `testSegmentsCoupesParLesTrous` : `[10, 20, nil, 30, 40]`, max 100, 400 × 100 → 2 segments de 2 points ; premier point `(0, 90)`.
  - `testValeurAuDelaPlafonnee` : `[150, 50]`, max 100 → premier point `y == 0`.
  - `testMaximumNulOuUneValeur` : → `[]`.
- [ ] **Step 2: Run** `swift test --filter "PresentationJaugesTests|GeometrieCourbeTests"` — Expected: FAIL.
- [ ] **Step 3: Implement** les types et règles ci-dessus.
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** `feat: themes, presentation des jauges et geometrie des courbes`.

### Task 3: Processus, âge, bandeaux et présentation complète

**Files:**
- Modify: `app/Sources/MonitorApp/Surveillance/PresentationSurveillance.swift`
- Modify: `app/Sources/MonitorApp/Sampler.swift` (ajout seulement)
- Test: `app/Tests/MonitorAppTests/Surveillance/PresentationProcessusTests.swift`

**Interfaces:**
- Consumes: Tâche 2 ; `ProcessSample`, `Scoring.rankingSize`.
- Produces:
  - `public enum CleTri: String, CaseIterable, Sendable { case score = "Score", cpu = "CPU", memoire = "Mémoire" }`.
  - `public struct LigneProcessus: Equatable, Sendable, Identifiable { id: Int32; nom: String; pid: String; cpu: String; memoire: String; score: String; fractionBarre: Double?; protege, nonPossede, coupable, arretable: Bool; echantillon: ProcessSample }`.
  - Sur `PresentationSurveillance` : `processus: [LigneProcessus]`, `ageListe: String?`, `bandeauPs: String?`, `bandeauErreur: String?`, et `public init(snapshot: Snapshot, historiques: Historiques, tri: CleTri, erreur: String?, maintenant: Date)`.
  - Sur `Sampler` : `public var historiques: Historiques` (les cinq tableaux existants).

Règles (reprises de `ProcessListView` et `SurveillanceView`) :
- Tri et dix premiers exactement comme `ProcessListView.classement`.
- Textes : `"%.1f %%"` (CPU), `"\(memMB) Mo"`, `"%.1f"` (score), PID en clair. `arretable = !isProtected && isOwned`.
- `fractionBarre` : tri score ou CPU → `min(1, cpu / 100)` ; tri mémoire → `memMB / memory.totalMB` borné à 1, `nil` si `memory == nil` ou `totalMB <= 0`.
- `ageListe` : les quatre états et textes exacts de `ProcessListView.ageDeLaMesure`, avec `maintenant` à la place de `Date()`.
- `bandeauPs` : les deux textes exacts du bandeau `procsFailed`, `nil` sinon.
- `bandeauErreur` : `"Dernière mesure en échec : \(erreur)"`, `nil` si `erreur == nil`.

- [ ] **Step 1: Write the failing tests**
  - `testDixPremiersSelonLeTri` : 12 processus → 10 lignes ; tri `.memoire` → premier = plus gros `memMB`.
  - `testBarreMemoireSansTotal` : `memory: nil`, tri `.memoire` → toutes les `fractionBarre == nil`.
  - `testBarreCPUBornee` : `cpu: 250` → `fractionBarre == 1`, `cpu == "250.0 %"` selon la locale POSIX de `String(format:)`.
  - `testArretable` : protégé → `false` ; non possédé → `false` ; possédé non protégé → `true`.
  - `testAgeQuatreEtats` : jamais mesurée sans échec → `"Première mesure de la liste en cours…"` ; jamais mesurée avec échec → `nil` ; mesurée il y a 4 s → `"N processus · mesurés il y a 4 s"` ; illisible avec date → `"… dernière mesure valable il y a 4 s"`.
  - `testBandeauErreur` : `erreur: "Boom"` → `"Dernière mesure en échec : Boom"`.
- [ ] **Step 2: Run** `swift test --filter PresentationProcessusTests` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** la suite complète — Expected: PASS.
- [ ] **Step 5: Commit** `feat: themes, presentation des processus et des bandeaux`.

### Task 4: État des actions de la Surveillance

**Files:**
- Create: `app/Sources/MonitorApp/Surveillance/EtatSurveillance.swift`
- Test: `app/Tests/MonitorAppTests/Surveillance/EtatSurveillanceTests.swift`

**Interfaces:**
- Consumes: `CleTri`, `MesureJauge`, `KillAction.Resultat`, `KillAction.Refus.message(pid:)`, `PrivilegedRunner.EchecDElevation`.
- Produces: `@MainActor public final class EtatSurveillance: ObservableObject` avec
  - `@Published public var tri: CleTri = .score`, `mesureCourbe: MesureJauge = .cpu`, `cibleArret: ProcessSample?`, `confirmationPurge = false` ;
  - `@Published public private(set) var pidsEnCours: Set<Int32>`, `messageArret: String?`, `purgeEnCours: Bool`, `messagePurgeErreur: String?`, `messagePurgeSucces: String?` ;
  - `public init(arreter: @escaping @Sendable (ProcessSample) -> KillAction.Resultat = { KillAction.reelle().arreter($0) }, purger: @escaping @Sendable () throws -> Void = { _ = try PrivilegedRunner().executer(.purge) })` ;
  - `public func lancerArret(_ cible: ProcessSample) async`, `public func lancerPurge() async`.

La logique et les textes sont ceux de `ProcessListView.lancerArret/message(pour:)` et `ActionBarView.lancerPurge` (déplacés, pas réécrits) ; le travail bloquant part dans `Task.detached`. L'objet est créé par l'`App` : il survit aux changements de thème.

- [ ] **Step 1: Write the failing tests**
  - `testArretVerrouilleLaLignePuisDonneLeMessage` : `arreter` factice qui dort 0,2 s et rend `.arrete(force: false)` ; pendant l'attente `pidsEnCours == [pid]` ; après, `pidsEnCours` vide et `messageArret == "\(nom) (PID \(pid)) a été arrêté."`.
  - `testDeuxArretsSeRecouvrent` : A puis B ; la fin de A ne retire que A.
  - `testPurgeAnnuleeSansMessage` : `purger` lève `.annuleParUtilisateur` → aucun message.
  - `testPurgeEchecStatut` : `.echecCommande(statut: 3)` → `"Échec de la libération de la mémoire (statut 3)."`.
- [ ] **Step 2: Run** `swift test --filter EtatSurveillanceTests` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — Expected: PASS.
- [ ] **Step 5: Commit** `feat: themes, etat partage des actions de la surveillance`.

### Task 5: Fondations visuelles, Réglages et enveloppes

**Files:**
- Create: `app/Sources/MonitorMac/Apparence/Palette.swift`, `Mouvement.swift`, `ReglagesView.swift`, `Enveloppes.swift` (les trois enveloppes)
- Modify: `app/Sources/MonitorMac/MonitorMacApp.swift`, `app/Sources/MonitorMac/ObservateurVisibilite.swift`

**Interfaces:**
- Consumes: Tâche 1.
- Produces (utilisés par les Tâches 6 à 8) :
  - `struct Palette { fond, surface, bordure, texte, secondaire, accent: Color; degrade: [Color]; mono: Bool; lueur: Bool; func couleur(_ n: Niveau?) -> Color; static func pour(_ r: ReglagesApparence, schema: ColorScheme) -> Palette }` et `EnvironmentValues.palette`.
  - `EnvironmentValues.fenetreVisible: Bool` (posé par `ContentView`) et `EnvironmentValues.reglagesApparence: ReglagesApparence`.
  - `enum Mouvement { static func valeur(_ reduire: Bool) -> Animation? /* .easeOut(duration: 0.4) */; static func onglet(_:) /* 0.2 */; static func theme(_:) /* 0.3 */ }` — `nil` si `reduire`.

Contenu :
- `Palette.pour` : les trois thèmes et leurs variantes, valeurs dans l'esprit des maquettes ; A et C toujours sombres, B suit `schema` en Auto ; texte courant à 4,5:1 au moins ; `couleur(nil)` = accent.
- `ReglagesView` (scène `Settings`, page « Apparence ») : trois vignettes cliquables (aperçu miniature dessiné de chaque thème), puis la variante du thème choisi ; `@AppStorage` avec les clés de la Tâche 1.
- `ContentView` : lit les réglages par `@AppStorage`, pose `palette`, `fenetreVisible`, `reglagesApparence` dans l'environnement ; choisit l'enveloppe du thème (A barre latérale ≈ 150 pt avec logo, onglets et nom du thème en bas qui ouvre les Réglages ; B capsule centrée en haut ; C rangée en majuscules et chasse fixe) autour de la `ZStack` d'onglets existante, qui ne change pas ; changement d'onglet en fondu-glissement `Mouvement.onglet`, de thème en fondu `Mouvement.theme` ; ⌘1…⌘4 par des boutons cachés `.keyboardShortcut("1", modifiers: .command)`… qui appellent `choisir(_:)`. Les onglets gardent leurs vues actuelles (Surveillance comprise jusqu'à la Tâche 6), sur `palette.fond`. La `BarreOnglets` actuelle est remplacée par les enveloppes.
- `MonitorMacApp` : ajoute `Settings { ReglagesView() }`.
- `ObservateurVisibilite` : observe aussi `NSWindow.willCloseNotification` de sa fenêtre et appelle `NSApp.terminate(nil)` (spec §5.1).

- [ ] **Step 1: Build** `cd app && swift build -c release --product MonitorMac` — Expected : succès, aucun avertissement nouveau.
- [ ] **Step 2: Run** `swift test` — Expected : tous verts.
- [ ] **Step 3: Vérifier** que `grep -rn "TabView\|Table(\|\.toolbar\|pickerStyle(.segmented)" app/Sources/MonitorMac/Apparence app/Sources/MonitorMac/MonitorMacApp.swift` ne rend rien.
- [ ] **Step 4: Commit** (fichiers un par un) `feat: themes, fondations, reglages et enveloppes`.

### Task 6: Briques partagées et Surveillance « Clair épuré »

**Files:**
- Create: `app/Sources/MonitorMac/Surveillance/Briques.swift` (`Anneau`, `Courbe`, `Squelette`, `SelecteurSegments`)
- Create: `app/Sources/MonitorMac/Surveillance/SurveillanceView.swift`, `SurveillanceClair.swift`
- Modify: `app/Sources/MonitorMac/MonitorMacApp.swift` (créer `EtatSurveillance` en `@StateObject`, brancher `SurveillanceView`)
- Delete: `GaugesView.swift`, `DiagnosticView.swift`, `ProcessListView.swift`, `ActionBarView.swift`, `Sparkline.swift` (garder l'extension `ProcessSample: Identifiable` dans `SurveillanceView.swift`)

**Interfaces:**
- Consumes: Tâches 2 à 5.
- Produces (utilisés par les Tâches 7 et 8) :
  - `struct Anneau: View { fraction: Double?; couleurs: [Color]; epaisseur: CGFloat; texte: String }` — aucun arc si `fraction == nil` ; anime la fraction avec `Mouvement.valeur`.
  - `struct Courbe: View { valeurs: [Double?]; maximum: Double; couleur: Color; remplissage: Bool; lueur: Bool }` — via `GeometrieCourbe` ; tracé progressif à la première apparition seulement.
  - `enum StyleSquelette { case reflet, pulsation, curseur }` et `struct Squelette: View { style: StyleSquelette }` — n'anime que si `fenetreVisible && !accessibilityReduceMotion`.
  - `struct SelecteurSegments<V: Hashable>: View { options: [(V, String)]; selection: Binding<V> }` — boutons SwiftUI.
  - `struct SurveillanceView: View { @ObservedObject var sampler: Sampler; @ObservedObject var etat: EtatSurveillance }` — construit `PresentationSurveillance(snapshot:historiques:tri:erreur:maintenant: Date())` (ou `nil` avant le premier instantané), choisit la vue du thème, pose les dialogues partagés d'arrêt et de purge (titres, boutons et messages repris mot pour mot des anciennes vues).
  - Forme d'une vue de thème : `struct SurveillanceClair: View { let presentation: PresentationSurveillance?; @ObservedObject var etat: EtatSurveillance }` ; `presentation == nil` = première mesure.

Contenu de `SurveillanceClair` (maquette B, §5.4) : verdict en pastille colorée, diagnostics ; cinq cartes blanches ombrées (grand chiffre, pastille de détail, `Courbe`) ; note swap ; liste des processus en carte, colonnes alignées, `SelecteurSegments` de tri, âge, bandeaux, « Arrêter » sur chaque ligne arrêtable (désactivé si `pidsEnCours` la contient), message d'arrêt ; « Libérer la mémoire » avec indicateur et messages ; bandeau d'erreur. Chargement : `Squelette(.pulsation)` aux places des cartes et des lignes, avec « Première mesure… » ; liste pas encore mesurée : lignes squelettes avec le texte d'âge.

- [ ] **Step 1: Build** et **Step 2: Run** `swift test` — Expected : succès.
- [ ] **Step 3: Vérifier** le même `grep` que la Tâche 5, étendu à `app/Sources/MonitorMac/Surveillance` — Expected : vide.
- [ ] **Step 4: Commit** `feat: themes, briques partagees et surveillance claire`.

### Task 7: Surveillance « Cartes sombres »

**Files:**
- Create: `app/Sources/MonitorMac/Surveillance/SurveillanceCartes.swift`
- Modify: `app/Sources/MonitorMac/Surveillance/SurveillanceView.swift` (brancher le thème)

**Interfaces:**
- Consumes: Tâches 5 et 6 (`Palette`, `Anneau`, `Courbe`, `Squelette`, `SelecteurSegments`, forme des vues de thème) ; `EtatSurveillance.mesureCourbe`.

Contenu (maquette A, §5.4) : bandeau de verdict en dégradé de son niveau, diagnostics dessous ; cinq cartes à `Anneau` (valeur au centre, détail dessous, couleur du niveau, accent si neutre) ; grande carte `Courbe` avec remplissage et `SelecteurSegments` sur `MesureJauge` ; liste des processus avec barre `fractionBarre` (aucune barre si `nil`), tri, âge, bandeaux, « Arrêter » ; note swap ; « Libérer la mémoire » en bouton d'accent ; cartes translucides (`.ultraThinMaterial` sur fond dégradé). Chargement : `Squelette(.reflet)`.

- [ ] **Step 1: Build** et **Step 2: Run** `swift test` — Expected: succès.
- [ ] **Step 3: Commit** `feat: themes, surveillance cartes sombres`.

### Task 8: Surveillance « Console néon »

**Files:**
- Create: `app/Sources/MonitorMac/Surveillance/SurveillanceConsole.swift`
- Modify: `app/Sources/MonitorMac/Surveillance/SurveillanceView.swift`

**Interfaces:**
- Consumes: Tâches 5 et 6.

Contenu (maquette C, §5.4) : police à chasse fixe partout ; ligne de verdict `[!] TENDU — <premier diagnostic>` (`[ok] SAIN` quand sain) avec curseur clignotant (arrêté si fenêtre cachée ou « Réduire les animations ») ; diagnostics en lignes `code  message` ; cinq cellules (`--` pour une mesure absente) ; grande `Courbe` à lueur avec sélecteur de mesure ; tableau PID / NOM / CPU / MÉM / SCORE avec tri, âge, bandeaux, `[arrêter]` ; note swap ; `[libérer la mémoire]`. Chargement : `Squelette(.curseur)` et « mesure en cours… ».

- [ ] **Step 1: Build** et **Step 2: Run** `swift test` — Expected: succès.
- [ ] **Step 3: Commit** `feat: themes, surveillance console neon`.

### Task 9: Mesures, documentation

**Files:**
- Modify: `docs/superpowers/specs/2026-12-22-themes-etape1-design.md` (§ Résultat)
- Modify: `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` (mention des thèmes)

- [ ] **Step 1: Run** pour chaque thème `app/scripts/mesure-perf.sh cartesSombres|clairEpure|consoleNeon` (un à la fois, fenêtre au premier plan) — Expected : CPU ≤ 4,5 % et registres sans croissance (écart ≤ 5) pour chacun.
- [ ] **Step 2: Écrire** les trois lignes de résultat dans une section « Résultat » de la spec ; une ligne dans la conception générale.
- [ ] **Step 3: Commit** `docs: themes etape 1, mesures`.
