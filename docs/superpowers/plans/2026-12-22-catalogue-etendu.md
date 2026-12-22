# Catalogue étendu et dossiers reconnus — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal :** huit nouvelles entrées dans le catalogue de l'onglet Espace disque, la reconnaissance de données d'outil dans l'Explorateur, et une vue qui liste et met à la Corbeille les `node_modules` de projets.

**Architecture :** A gagne des constantes de catalogue, une commande Go et un environnement supplémentaire par commande. B gagne une règle pure de reconnaissance, un événement de parcours `.nodeModules`, une soustraction « fondue » dans l'arbre, et deux actions de modèle ; la vue ajoute une légende par ligne et une feuille `node_modules`.

**Tech Stack :** Swift 6 strict, SwiftUI, macOS 13, XCTest, SwiftPM.

**Spec :** `docs/superpowers/specs/2026-12-22-catalogue-etendu-design.md`

## Global Constraints

- Conventions du dépôt : français, commentaires sans accents, chaînes affichées accentuées.
- A : suppression définitive uniquement sur un contenu retéléchargé par son outil ; arguments d'outil constants, jamais de coquille ; une mesure absente jamais affichée 0.
- B : Corbeille uniquement ; contrôle « sous la racine, sans lien » au moment de l'action ; un `node_modules` incomplet affiché « ≥ X » et exclu de « Tout ».
- `node_modules` relevés : jamais sous un élément caché de premier niveau, sous `~/Library`, ni dans un paquet ; jamais un `node_modules` imbriqué dans un autre ; refusés/illisibles non relevés.
- Aucun test ne lance un vrai outil, ne parcourt le vrai dossier personnel ni n'utilise la vraie Corbeille ; aucun `sleep` suivi d'une assertion.
- Ne jamais toucher ni indexer `app/Tests/MonitorAppTests/SamplerTests.swift` et `app/Tests/MonitorCoreTests/ConcordanceTests.swift`.
- `cd app && swift test` vert à chaque commit.

## Review Focus

1. **`node_modules` d'outil installé** (`~/.nvm/versions/node/v20/lib/node_modules`, `~/.vscode/extensions/x/node_modules`) : jamais relevé. → Task 3.
2. **`node_modules` imbriqué** (`projet/node_modules/a/node_modules`) : seul le parent est relevé, une fois. → Task 3.
3. **« Tout mettre à la Corbeille » avec un échec au milieu** : les suivants partent quand même ; résumé « n déplacés, m échecs » ; l'arbre n'est réduit que des réussis. → Task 4.
4. **Petit `node_modules` fondu dans « Autres éléments »** : après Corbeille, taille des ancêtres et de la ligne « Autres » réduites, nombre − 1, ligne retirée si elle tombe à 0. → Task 4.
5. **Cache Go déplacé ailleurs** : entrée non proposée (racine absente) ; quand proposée, `GOMODCACHE` passé à la commande égale la racine mesurée. → Task 1.

---

### Task 1 : Catalogue — huit entrées, commande Go, Hugging Face séparé

**Files :** Modify `Sources/MonitorApp/EspaceDisque/Catalogue.swift`, `Sources/MonitorApp/EspaceDisque/OutilCommande.swift` ; Test `Tests/MonitorAppTests/EspaceDisque/CatalogueTests.swift`, `Tests/MonitorAppTests/EspaceDisque/OutilCommandeTests.swift`

**Interfaces — Produces :**
```swift
// OutilCommande
case goNettoieModules              // executable "go", arguments ["clean", "-modcache"], delai (300, 330)
public func environnementSupplementaire(home: URL) -> [String: String]   // [:] sauf goNettoieModules → ["GOMODCACHE": home/go/pkg/mod]
// ExecuteurOutilSysteme.executer fusionne environnementSupplementaire(home:) par-dessus environnement(...)
// repertoiresCandidats ajoute "/usr/local/go/bin" juste apres "/usr/local/bin"
```
Entrées : le tableau §4 de la spec, verbatim (ids `gradle`, `cargo`, `pubCache`, `cocoapods`, `bun`, `goModules`, `huggingface`, `deviceSupport`), explications du §4 ; `goModules` : `.outil(.goNettoieModules)`, `outilRequis: "go"` ; `cachesOutils` exclut `.cache/uv` **et** `.cache/huggingface`.

- [ ] **Step 1 : tests**
```swift
func testNouvellesEntrees() { XCTAssertTrue(Set(ids).isSuperset(of: ["gradle","cargo","pubCache","cocoapods","bun","goModules","huggingface","deviceSupport"])) }
func testHuggingfaceSorteDesCachesOutils() { XCTAssertTrue(c["cachesOutils"]!.exclusions.contains(c["huggingface"]!.racines[0])) ; XCTAssertEqual(c["huggingface"]!.risque, .aVerifier) }
func testGoForceGOMODCACHE() { XCTAssertEqual(OutilCommande.goNettoieModules.environnementSupplementaire(home: URL(fileURLWithPath: "/Users/t"))["GOMODCACHE"], "/Users/t/go/pkg/mod") ;
    XCTAssertEqual(OutilCommande.goNettoieModules.arguments, ["clean", "-modcache"]) }
func testAutresCommandesSansEnvironnementSupplementaire() { for c in OutilCommande.allCases where c != .goNettoieModules { XCTAssertTrue(c.environnementSupplementaire(home: home).isEmpty) } }
func testGoDansLesRepertoiresCandidats() { … }   // "/usr/local/go/bin" present, apres "/usr/local/bin"
```
Les tests existants « tout sous home », « ids uniques » et la liste d'ids attendus sont mis à jour.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: huit emplacements de plus dans le catalogue, cache Go`

---

### Task 2 : Reconnaissance (Explorateur)

**Files :** Create `Sources/MonitorApp/Explorateur/Reconnaissance.swift` ; Test `Tests/MonitorAppTests/Explorateur/ReconnaissanceTests.swift`

**Interfaces — Produces :**
```swift
public struct Reconnaissance: Equatable, Sendable { public let etiquette: String; public let explication: String }
public struct ReconnaisseurExplorateur: Sendable {
    public init(racine: URL)
    /// nil si aucune regle ; les chemins exacts (relatifs a la racine) avant la regle de nom `node_modules`.
    public func reconnaitre(_ noeud: Noeud) -> Reconnaissance?
}
```
Règles et textes : tableau §5 de la spec, verbatim (avec l'explication Android de §5 mise à jour), y compris pour `~/.rustup` la commande `rustup toolchain uninstall`. La règle « Géré dans Espace disque » reste dans `PolitiqueExplorateur`, pas ici. Comparaisons via `CheminsEspaceDisque.normalise` des deux côtés.

- [ ] **Step 1 : tests** — un test par règle (`.rustup`, `.nvm/versions`, `.ollama/models`, `.android`, `Library/Developer/Xcode/Archives`, `Desktop/p/node_modules`) ; `Desktop/p` → nil ; `.nvm` (parent) → nil ; `Desktop/node_modules_old` → nil.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: reconnaissance des donnees d'outil dans l'explorateur`

---

### Task 3 : Relevé des `node_modules` pendant le parcours

**Files :** Modify `Sources/MonitorApp/Explorateur/Parcoureur.swift` ; Test `Tests/MonitorAppTests/Explorateur/ParcoureurTests.swift`

**Interfaces — Produces :**
```swift
public struct DossierNodeModules: Identifiable, Equatable, Sendable {
    public let id: String       // meme forme d'id que les noeuds (chemin normalise)
    public let url: URL
    public let taille: Int64
    public let complet: Bool    // false si non termine (annulation)
}
// EvenementParcours gagne :
case nodeModules(DossierNodeModules)
```
- Émis quand un dossier nommé exactement `node_modules` est terminé (ou interrompu : `complet: false`), sauf si : le premier composant de son chemin relatif commence par `.` ou vaut `Library` ; il est dans un paquet ; un de ses ancêtres s'appelle `node_modules` ; son état est `.accesRefuse` ou `.illisible`.
- Le parcours mesure normalement le `node_modules` (sa taille compte pour son parent) ; seul le relevé des imbriqués est coupé.

- [ ] **Step 1 : tests** (racine temporaire, seuil 10 000, un collecteur d'événements)
```swift
func testNodeModulesDeProjetReleveMemePetit() { … }      // Desktop/p/node_modules (100 o) → 1 evenement, taille > 0, complet
func testNodeModulesImbriqueUneSeuleFois() { … }         // p/node_modules/a/node_modules → 1 seul, celui de p
func testNodeModulesDOutilIgnores() { … }                // .nvm/versions/node/v20/lib/node_modules, .vscode/extensions/x/node_modules, Library/x/node_modules, App.app/Contents/node_modules → 0
func testNodeModulesRefuseNonReleve() { … }              // node_modules en 0o000 → 0
func testNodeModulesInterrompu() { … }                   // annulation pendant → complet == false si emis
```
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: releve des node_modules de projets pendant l'analyse`

---

### Task 4 : Arbre et modèle — soustraction fondue, actions `node_modules`, reconnaissance

**Files :** Modify `Sources/MonitorApp/Explorateur/Noeud.swift`, `Sources/MonitorApp/Explorateur/ExplorateurModele.swift` ; Test `NoeudTests.swift`, `ExplorateurModeleTests.swift`

**Interfaces — Produces :**
```swift
// Noeud
/// Soustrait `octets` d'un element fondu sous l'ancetre conserve `ancetreId` :
/// taille de chaque noeud de la racine a l'ancetre, et de son enfant « Autres elements » (taille, nombre - 1 ; retire a 0).
/// Rend false si l'ancetre est introuvable.
@discardableResult public mutating func soustraireFondu(ancetreId: String, octets: Int64) -> Bool
/// Id du noeud conserve le plus profond dont l'id est un prefixe (composant entier) de `id`.
public func ancetreConserve(de id: String) -> String?

// ExplorateurModele
@Published public private(set) var nodeModules: [DossierNodeModules]   // trie par taille decroissante, vide a chaque analyser()
public var totalNodeModulesJetables: Int64 { get }                     // somme des complets
public func reconnaissance(pour noeud: Noeud) -> Reconnaissance?
public func jeterNodeModules(_ id: String) async -> Bool
public struct BilanCorbeille: Equatable, Sendable { public let deplaces: Int; public let echecs: Int }
public func jeterTousNodeModules() async -> BilanCorbeille              // complets seulement, un par un
@Published public private(set) var messageNodeModules: String?
```
- `jeterNodeModules` : refuse pendant `.enCours` ; mêmes contrôles que `jeter` (url sous la racine normalisée, pas de lien) mais **sans** la politique (règle §6 de la spec) ; Corbeille hors du fil principal ; succès → si l'id est un nœud de l'arbre, `retirer(id:)` ; sinon `soustraireFondu(ancetreId: ancetreConserve(de: id), octets: taille)` ; l'entrée quitte `nodeModules`.
- `jeterTousNodeModules` : boucle sur une copie des complets ; un échec n'arrête pas ; `messageNodeModules` = « n déplacés dans la Corbeille, m échecs — l'espace sera libéré quand vous la viderez. » (sans « , m échecs » si 0).
- Les événements `.nodeModules` sont filtrés par génération comme les autres.

- [ ] **Step 1 : tests**
```swift
// NoeudTests
func testSoustraireFonduReduitAutresEtAncetres() { … }   // ancetre A (500, dont Autres 120 nombre 3) ; soustraire 40 → A 460, Autres 80 nombre 2, racine -40
func testSoustraireFonduRetireAutresAZero() { … }
func testAncetreConserveParComposant() { … }             // id "/r/a/bc" n'a pas pour ancetre "/r/a/b"
// ExplorateurModeleTests (CorbeilleFactice qui peut echouer sur une URL donnee)
func testToutJeterContinueApresUnEchec() async { … }     // 3 node_modules, echec sur le 2e → bilan (2, 1), arbre reduit des 2
func testIncompletExcluDeTout() async { … }
func testPetitNodeModulesFonduSoustrait() async { … }
func testNodeModulesRefuseHorsRacineOuLien() async { … }
```
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: node_modules dans le modele de l'explorateur`

---

### Task 5 : Interface

**Files :** Modify `Sources/MonitorMac/ExplorateurView.swift`

- [ ] **Step 1 :** sous chaque ligne, si `modele.reconnaissance(pour:)` rend une valeur : étiquette en gras + explication en `.caption`.
- [ ] **Step 2 :** en-tête : bouton « node_modules (n) — X » (n = nombre total, X = `totalNodeModulesJetables`), actif en phase `.termine`/`.arrete` et n > 0 ; ouvre une feuille.
- [ ] **Step 3 :** feuille : phrase « Dépendances de vos projets, retéléchargées par npm install (ou yarn, pnpm, bun). Les node_modules des outils installés ne sont pas listés. » ; liste (chemin du projet relatif à la racine, taille via `AffichageTaille` — « ≥ X » si incomplet —, « Afficher », « Mettre à la Corbeille ») ; « Tout mettre à la Corbeille » avec confirmation « Mettre n dossiers node_modules (X) à la Corbeille ? » / « L'espace ne sera libéré qu'en vidant la Corbeille. » ; `messageNodeModules` affiché ; un indicateur pendant l'envoi groupé, boutons désactivés.
- [ ] **Step 4 :** `swift build && swift test` — vert. Ne pas lancer l'app.
- [ ] **Step 5 :** commit `feat: vue node_modules et dossiers reconnus dans l'explorateur`

---

### Task 6 : Documentation

**Files :** Modify `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` (paragraphes Espace disque et Explorateur : nouvelles entrées, reconnaissance, vue node_modules ; renvoi à la spec C) ; `docs/superpowers/specs/2026-12-22-catalogue-etendu-design.md` (en-tête « validée et livrée ») ; `docs/superpowers/specs/2026-12-22-diagnostic-espace-disque-design.md` §1 (C livré).

- [ ] **Step 1 :** rédiger. **Step 2 :** commit `docs: catalogue etendu dans la conception generale`
