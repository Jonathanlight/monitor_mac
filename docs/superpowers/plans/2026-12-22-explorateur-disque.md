# Explorateur de disque — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal :** un onglet « Explorateur » qui parcourt tout le dossier personnel une fois,
présente une liste triée par taille qu'on parcourt, et met à la Corbeille ce que
l'utilisateur choisit.

**Architecture :** dans `MonitorApp/Explorateur/` : un arbre pur (`Noeud`), un
parcoureur synchrone injectable (racine, seuil, annulation, progression), une
politique d'actions pure, une Corbeille derrière un protocole, et un modèle
`@MainActor` qui lance le parcours sur une `DispatchQueue` dédiée et publie
l'arbre au fil de l'eau. `MonitorMac` ajoute l'onglet et une sélection d'onglet pilotée.

**Tech Stack :** Swift 6 (concurrence stricte), SwiftUI, macOS 13, XCTest, SwiftPM.

**Spec :** `docs/superpowers/specs/2026-12-22-explorateur-disque-design.md`

## Global Constraints

- macOS 13, Swift 6 strict ; tout ce qui traverse une file ou une tâche est `Sendable`.
- Français : identifiants et commentaires (commentaires sans accents), chaînes affichées accentuées.
- Rien hors du dossier personnel (racine injectée) ; jamais de frontière de volume franchie ; `~/Library/CloudStorage` et `~/Library/Mobile Documents` jamais parcourus.
- Espace **alloué** (`.totalFileAllocatedSizeKey`), fichiers réguliers ; liens symboliques jamais suivis.
- Seuil de conservation : **100 Mo** (`100_000_000` octets) pour fichiers et dossiers ; en dessous, fondus dans « Autres éléments (n) ».
- Une taille issue d'un sous-arbre refusé, illisible ou non terminé s'affiche « ≥ X », jamais comme exacte ; un dossier refusé n'affiche jamais 0.
- Mise à la Corbeille uniquement (`FileManager.trashItem`), jamais de suppression définitive ; message : l'espace sera libéré en vidant la Corbeille.
- Parcours sur `DispatchQueue(label:qos: .utility)` dédiée, jamais sur le pool coopératif ; annulation vérifiée à chaque entrée.
- Réutiliser `CheminsEspaceDisque` (`MonitorApp/EspaceDisque/Mesure.swift`) pour normaliser et classer les erreurs ; ne pas dupliquer.
- Aucun test ne parcourt le vrai dossier personnel ni ne met un vrai fichier à la Corbeille ; aucun `sleep` suivi d'une assertion.
- `cd app && swift test` vert à chaque commit.

## Review Focus

1. **Lien symbolique de la maison vers un gros dossier ailleurs** (`~/gros -> /Volumes/X`) : ni suivi ni compté. → Task 2.
2. **Sous-dossier refusé profondément** (`chmod 000`) : nœud « Accès refusé », tous ses ancêtres marqués minimum (« ≥ »), aucun 0. → Task 2.
3. **Mise à la Corbeille qui échoue** (fichier verrouillé) : arbre inchangé, message d'échec sur la ligne, aucun « déplacé ». → Task 4.
4. **« Arrêter » puis « Analyser à nouveau »** : l'arbre partiel est marqué incomplet ; aucun résultat de l'ancien parcours ne se publie dans le nouveau. → Task 4.
5. **Éléments sensibles** : `~/.ssh` protégé mais son contenu jetable ; une VM `.utm` jetable ; `Photos Library.photoslibrary` non. → Task 3.

---

## Structure des fichiers

| Fichier | Responsabilité |
|---|---|
| `Sources/MonitorApp/Explorateur/Noeud.swift` | `Noeud`, `GenreNoeud`, `EtatNoeud`, navigation et retrait avec soustraction |
| `Sources/MonitorApp/Explorateur/Parcoureur.swift` | parcours du disque → `Noeud`, élagage au seuil, progression, annulation |
| `Sources/MonitorApp/Explorateur/PolitiqueExplorateur.swift` | quelle action est permise sur un nœud |
| `Sources/MonitorApp/Explorateur/Corbeille.swift` | protocole `Corbeille`, `CorbeilleSysteme` |
| `Sources/MonitorApp/Explorateur/ExplorateurModele.swift` | `@MainActor ObservableObject` |
| `Sources/MonitorMac/ExplorateurView.swift` | onglet |
| `Sources/MonitorMac/MonitorMacApp.swift` | 3ᵉ onglet, sélection pilotée |
| `Sources/MonitorMac/EspaceDisqueView.swift` | rien (la bascule passe par la sélection) |

Tests : `Tests/MonitorAppTests/Explorateur/<Type>Tests.swift`.

---

### Task 1 : Noeud — arbre, navigation, retrait

**Files :** Create `Sources/MonitorApp/Explorateur/Noeud.swift` ; Test `Tests/MonitorAppTests/Explorateur/NoeudTests.swift`

**Interfaces — Produces :**
```swift
public enum GenreNoeud: Equatable, Sendable { case dossier, paquet, fichier, autres(nombre: Int), nuage }
public enum EtatNoeud: Equatable, Sendable { case complet, enCours, incomplet, accesRefuse, illisible }
public struct Noeud: Identifiable, Equatable, Sendable {
    public let id: String          // chemin normalise ; pour « autres » : chemin du parent + "#autres"
    public let url: URL
    public let nom: String
    public let genre: GenreNoeud
    public var taille: Int64
    public var etat: EtatNoeud
    public var minimum: Bool       // vrai si ce noeud ou un descendant n'est pas `.complet`
    public var enfants: [Noeud]    // tries par taille decroissante ; vide hors .dossier
    public init(id: String, url: URL, nom: String, genre: GenreNoeud, taille: Int64,
                etat: EtatNoeud, minimum: Bool, enfants: [Noeud])
    public var estNavigable: Bool  // genre == .dossier && etat == .complet|.incomplet && !enfants.isEmpty
    public func descendant(chemin ids: [String]) -> Noeud?      // [] = self
    /// Retire le descendant `id`, soustrait sa taille de chaque ancetre ; rend la taille retiree.
    public mutating func retirer(id: String) -> Int64?
    /// Remplace l'enfant direct de meme id (publication au fil de l'eau), re-trie, recalcule taille et minimum.
    public mutating func remplacerEnfant(_ enfant: Noeud)
}
```

- [ ] **Step 1 : tests**
```swift
func testRetirerSoustraitDeTousLesAncetres() {
    var r = arbre(["a": ["a/b": ["a/b/gros": 300]], "c": 200])   // aide de test : construit des Noeud
    XCTAssertEqual(r.retirer(id: id("a/b/gros")), 300)
    XCTAssertEqual(r.taille, 200)
    XCTAssertEqual(r.descendant(chemin: [id("a")])?.taille, 0)
}
func testRetirerInconnuRendNil() { var r = arbre(["c": 200]); XCTAssertNil(r.retirer(id: "/nexiste")); XCTAssertEqual(r.taille, 200) }
func testRemplacerEnfantRetrieEtPropageMinimum() {
    var r = arbre(["a": 100, "b": 50])
    r.remplacerEnfant(noeud("b", 500, etat: .accesRefuse))
    XCTAssertEqual(r.enfants.map(\.nom), ["b", "a"]); XCTAssertEqual(r.taille, 600); XCTAssertTrue(r.minimum)
}
func testDescendantParChemin() { … }   // chemin [a, a/b] rend b ; chemin invalide rend nil
```
- [ ] **Step 2 :** `swift test --filter NoeudTests` — échec de compilation.
- [ ] **Step 3 :** implémenter. `taille` d'un dossier = somme des enfants (y compris « autres ») ; `minimum` = `etat != .complet || enfants.contains(where: \.minimum)`.
- [ ] **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: arbre de l'explorateur de disque`

---

### Task 2 : Parcoureur

**Files :** Create `Sources/MonitorApp/Explorateur/Parcoureur.swift` ; Test `Tests/MonitorAppTests/Explorateur/ParcoureurTests.swift`

**Interfaces :**
- Consumes : `Noeud` (Task 1), `CheminsEspaceDisque.normalise/est` (A).
- Produces :
```swift
public enum EvenementParcours: Sendable {
    case debut(enfants: [Noeud])                 // enfants directs de la racine, etat .enCours, taille 0
    case enfantTermine(Noeud, termines: Int, total: Int)
    case dossierCourant(String)                  // chemin relatif, au plus 4 par seconde
}
public final class JetonAnnulation: @unchecked Sendable {   // NSLock
    public init(); public func annuler(); public var estAnnule: Bool { get }
}
public struct Parcoureur: Sendable {
    public static let seuil: Int64 = 100_000_000
    public static let nonParcourus = ["Library/CloudStorage", "Library/Mobile Documents"]
    public init(racine: URL = URL(fileURLWithPath: NSHomeDirectory()), seuil: Int64 = Parcoureur.seuil)
    public let racine: URL
    /// Synchrone. Rend la racine complete (ou partielle, etat .incomplet, si annule).
    public func parcourir(jeton: JetonAnnulation, evenement: @Sendable (EvenementParcours) -> Void) -> Noeud
}
```
- Règles : `contentsOfDirectory(at:includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .volumeIdentifierKey], options: [])` dossier par dossier (récursion manuelle) ; lien symbolique : ignoré (ni nœud ni taille) ; volume différent de la racine (`isEqual` sur `volumeIdentifier`) : ignoré ; chemins `nonParcourus` : nœud `genre .nuage`, taille 0, `etat .complet`, non parcouru ; paquet (`isPackage`) : mesuré récursivement, gardé comme `.paquet` sans enfants ; échec de listing d'un dossier : nœud `.accesRefuse` (via `CheminsEspaceDisque.est(_, absente: false)`) ou `.illisible`, taille 0, `minimum` vrai ; annulation : chaque dossier non terminé devient `.incomplet`, on rend immédiatement.
- Élagage dès qu'un dossier est terminé : enfants (fichiers et dossiers) `< seuil` fondus dans un nœud `.autres(nombre:)` d'id `<chemin>#autres` (absent si 0 élément) ; un enfant refusé ou illisible est **toujours gardé** même sous le seuil (sinon le « ≥ » perdrait sa cause).

- [ ] **Step 1 : tests** (racine temporaire, `seuil` réduit à `10_000` pour des fichiers de test petits)
```swift
func testElagageSousLeSeuil() throws {
    try ecrire("gros.bin", 50_000); try ecrire("p1", 100); try ecrire("p2", 100); try ecrire("dos/petit", 100)
    let r = parcourir()
    XCTAssertEqual(r.enfants.count, 2)
    XCTAssertEqual(r.enfants[0].nom, "gros.bin")
    XCTAssertEqual(r.enfants[1].genre, .autres(nombre: 3))      // p1, p2, dos (dossier sous le seuil)
    XCTAssertEqual(r.enfants[1].id, r.id + "#autres")
}
func testLienSymboliqueNonSuiviNiCompte() throws { … }      // lien vers dossier temp de 80 000 o → r.taille == 0, aucun noeud
func testSousDossierRefuseMarqueLesAncetres() throws {     // a/b en 0o000 → noeud b .accesRefuse, a.minimum, racine.minimum ; taille de b == 0 mais b present
    …; XCTAssertEqual(b.etat, .accesRefuse); XCTAssertTrue(a.minimum); XCTAssertTrue(r.minimum)
}
func testNuageNonParcouru() throws { try ecrire("Library/CloudStorage/x", 50_000); let c = …; XCTAssertEqual(c.genre, .nuage); XCTAssertEqual(c.taille, 0) }
func testPaquetSansEnfants() throws { try ecrire("vm.utm/disk.img", 50_000); let p = …; XCTAssertEqual(p.genre, .paquet); XCTAssertTrue(p.enfants.isEmpty); XCTAssertGreaterThan(p.taille, 0) }
func testEvenementsDebutPuisUnParEnfant() throws { … }     // 3 dossiers de premier niveau → .debut(3 enfants .enCours) puis 3 .enfantTermine, total 3, termines 1…3
func testAnnulationRendUnArbreIncomplet() throws { … }     // jeton annule depuis le callback du 1er .enfantTermine → racine .incomplet, minimum
```
Note : `.utm` n'est un paquet que si le système le déclare ; si `isPackage` est faux en test, créer le paquet avec l'extension `.app` et un `Contents/Info.plist`.
- [ ] **Step 2 :** `swift test --filter ParcoureurTests` — échec de compilation.
- [ ] **Step 3 :** implémenter.
- [ ] **Step 4 :** PASS, puis suite complète.
- [ ] **Step 5 :** commit `feat: parcoureur du dossier personnel`

---

### Task 3 : Politique d'actions et Corbeille

**Files :** Create `Sources/MonitorApp/Explorateur/PolitiqueExplorateur.swift`, `Sources/MonitorApp/Explorateur/Corbeille.swift` ; Test `Tests/MonitorAppTests/Explorateur/PolitiqueExplorateurTests.swift`

**Interfaces — Produces :**
```swift
public enum RaisonProtection: Equatable, Sendable {
    case racine, dossierStandard, library, elementCache, bibliotheque, regroupement, nuage, parcoursEnCours
    public var explication: String   // texte affiche, ex. « Dossier système de votre compte : videz-en le contenu. »
}
public enum ActionPermise: Equatable, Sendable { case corbeille, afficherSeulement(RaisonProtection), gereParCatalogue }
public struct PolitiqueExplorateur: Sendable {
    public static let dossiersStandard: Set<String> = ["Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"]
    public static let bibliotheques: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary"]
    public init(racine: URL, racinesCatalogue: [URL])
    public func action(pour noeud: Noeud) -> ActionPermise
}
public protocol Corbeille: Sendable { func jeter(_ url: URL) throws }
public struct CorbeilleSysteme: Corbeille { public init() }   // FileManager.default.trashItem(at:resultingItemURL: nil)
```
- Ordre d'évaluation : genre `.autres` → `regroupement` ; `.nuage` → `nuage` ; égal à une racine du catalogue → `gereParCatalogue` ; égal à la racine → `racine` ; enfant direct de la racine nommé dans `dossiersStandard` → `dossierStandard` ; enfant direct dont le nom commence par `.` → `elementCache` ; `racine/Library/X` (profondeur relative ≤ 2 sous Library) → `library` ; paquet dont l'extension ∈ `bibliotheques` → `bibliotheque` ; sinon `corbeille`. Comparaisons sur `CheminsEspaceDisque.normalise`.
- Les racines du catalogue viennent de `Catalogue.standard(home:).flatMap(\.racines)` (le modèle les passe, Task 4).

- [ ] **Step 1 : tests**
```swift
func testSshProtegeMaisSonContenuJetable() {
    XCTAssertEqual(p.action(pour: noeud(".ssh", .dossier)), .afficherSeulement(.elementCache))
    XCTAssertEqual(p.action(pour: noeud(".ssh/vieille_cle", .fichier)), .corbeille)
}
func testVmJetablePhotosNon() {
    XCTAssertEqual(p.action(pour: noeud("Documents/vm.utm", .paquet)), .corbeille)
    XCTAssertEqual(p.action(pour: noeud("Pictures/Photos Library.photoslibrary", .paquet)), .afficherSeulement(.bibliotheque))
}
func testCatalogueAvantDossierStandard() { XCTAssertEqual(p.action(pour: noeud("Downloads", .dossier)), .gereParCatalogue)
    XCTAssertEqual(p.action(pour: noeud("Downloads/film.mkv", .fichier)), .corbeille) }
func testLibraryDeuxNiveaux() {
    XCTAssertEqual(p.action(pour: noeud("Library/Application Support", .dossier)), .afficherSeulement(.library))
    XCTAssertEqual(p.action(pour: noeud("Library/Application Support/VieilleApp", .dossier)), .corbeille)
    XCTAssertEqual(p.action(pour: noeud("Library/Caches", .dossier)), .gereParCatalogue)
}
func testRacineEtStandard() { … }   // racine → .racine ; Desktop → .dossierStandard ; Desktop/projet → .corbeille
func testRegroupementEtNuage() { … }
```
(`p` = `PolitiqueExplorateur(racine: /Users/test, racinesCatalogue: Catalogue.standard(home: /Users/test).flatMap(\.racines))` ; chemins fictifs, la normalisation ne touche pas le disque pour un chemin inexistant.)
- [ ] **Step 2 :** échec de compilation. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: politique d'actions de l'explorateur et corbeille`

---

### Task 4 : ExplorateurModele

**Files :** Create `Sources/MonitorApp/Explorateur/ExplorateurModele.swift` ; Test `Tests/MonitorAppTests/Explorateur/ExplorateurModeleTests.swift` (une `CorbeilleFactice` qui enregistre les URL et peut lever)

**Interfaces — Produces :**
```swift
@MainActor public final class ExplorateurModele: ObservableObject {
    public enum Phase: Equatable { case accueil, enCours(termines: Int, total: Int, dossier: String), arrete, termine }
    @Published public private(set) var phase: Phase
    @Published public private(set) var racine: Noeud?
    @Published public private(set) var chemin: [String]        // ids du fil d'Ariane, [] = racine
    @Published public private(set) var messages: [String: String]  // par id de noeud
    public init(parcoureur: Parcoureur = Parcoureur(), corbeille: Corbeille = CorbeilleSysteme(),
                racinesCatalogue: [URL] = Catalogue.standard(home: URL(fileURLWithPath: NSHomeDirectory())).flatMap(\.racines))
    public var courant: Noeud? { get }
    public func analyser()                    // annule le parcours precedent, repart de zero
    public func arreter()
    public func ouvrir(_ id: String)          // seulement si l'enfant est estNavigable
    public func remonter(a index: Int)        // -1 = racine
    public func action(pour noeud: Noeud) -> ActionPermise   // politique ; .corbeille devient .afficherSeulement(.parcoursEnCours) pendant .enCours
    public func jeter(_ id: String) async
}
```
- Le parcours tourne sur une `DispatchQueue(label: "explorateur.parcours", qos: .utility)` propre à l'instance ; les événements reviennent sur l'acteur principal (`Task { @MainActor in … }`) estampillés d'un numéro de génération ; tout événement d'une génération dépassée est ignoré. `.debut` crée la racine (`etat .enCours`) ; `.enfantTermine` → `remplacerEnfant` ; la fin remplace la racine entière.
- `arreter()` annule le jeton ; la racine rendue (incomplète) remplace l'arbre, phase `.arrete`.
- `jeter` : refuse si l'action n'est pas `.corbeille` ; vérifie que `normalise(url)` commence par `normalise(racine) + "/"` ; appelle `corbeille.jeter` hors du fil principal ; succès → `racine.retirer(id:)`, message sur le parent courant « « nom » déplacé dans la Corbeille — l'espace sera libéré quand vous la viderez. » ; échec → message sur la ligne « Impossible de mettre à la Corbeille : <localizedDescription> », arbre inchangé.

- [ ] **Step 1 : tests** (racine temporaire, `Parcoureur(racine:seuil: 10_000)`, `sonderAsync` réutilisé depuis `Tests/MonitorAppTests/EspaceDisque/Factices.swift`)
```swift
func testAnalyseCompletePuisNavigation() async { … }     // phase .termine ; ouvrir(dossier) → courant == ce dossier
func testJeterRetireEtAnnonceLaCorbeille() async { … }   // taille racine diminue de la taille du fichier ; message contient "quand vous la viderez" ; corbeille.recues == [url]
func testEchecCorbeilleNeChangeRien() async { … }        // CorbeilleFactice lève → taille inchangée, message "Impossible de mettre à la Corbeille"
func testPasDeCorbeillePendantLeParcours() async { … }   // file suspendue après .debut publié : phase .enCours ; action(pour: fichier) == .afficherSeulement(.parcoursEnCours) ; reprise → .corbeille
func testRelanceNIgnorePasLaGeneration() async { … }     // analyser(); analyser() immédiatement → la racine finale ne contient qu'un seul jeu d'enfants, phase .termine
func testJeterRefuseHorsRacine() async { … }             // id d'un noeud dont l'url est hors racine → corbeille jamais appelée
```
Pour tenir l'état `.enCours` de façon déterministe, rendre `ExplorateurModele.init` capable de recevoir une file d'exécution : paramètre interne `file: DispatchQueue? = nil` ; le test passe une file qu'il **suspend** (`file.suspend()`) avant `analyser()` et reprend ensuite.
- [ ] **Step 2 :** échec de compilation. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: modele de l'explorateur de disque`

---

### Task 5 : Interface — onglet Explorateur et sélection d'onglet

**Files :** Create `Sources/MonitorMac/ExplorateurView.swift` ; Modify `Sources/MonitorMac/MonitorMacApp.swift`

- [ ] **Step 1 : `MonitorMacApp`** : `enum Onglet: Hashable { case surveillance, espaceDisque, explorateur }`, `@State private var onglet: Onglet = .surveillance`, `TabView(selection: $onglet)` avec `.tag(...)` ; `ExplorateurModele` en `@StateObject` ; `ExplorateurView(modele:, ouvrirEspaceDisque: { onglet = .espaceDisque })`. Troisième onglet « Explorateur », `systemImage: "folder"`.
- [ ] **Step 2 : `ExplorateurView`** selon le croquis §6 de la spec :
  - phase `.accueil` : texte d'accueil (parcours de plusieurs minutes ; macOS peut demander l'accès au Bureau, aux Documents et aux Téléchargements), bouton « Analyser mon dossier personnel », bouton « Accès complet au disque… » (même URL que `EspaceDisqueView`) ;
  - en-tête : fil d'Ariane (`~` › … cliquable → `remonter(a:)`), progression `termines/total` + dossier courant + « Arrêter » pendant `.enCours`, « Analyser à nouveau » sinon ;
  - `List` des enfants du nœud courant : nom, barre proportionnelle au plus gros enfant du niveau, taille (`ByteCountFormatter .file`, préfixée « ≥ » si `minimum`, « incomplet » si `.incomplet`), « Accès refusé par macOS » / « Taille inconnue » / « Stockage en ligne — non analysé » selon état/genre, indicateur si `.enCours` ; double-clic ou chevron → `ouvrir` si `estNavigable` ;
  - sélection d'une ligne ; boutons bas « Afficher dans le Finder » et « Mettre à la Corbeille » (activé seulement si `action == .corbeille`) ; pour `.gereParCatalogue` : étiquette « Géré dans Espace disque » + bouton qui appelle `ouvrirEspaceDisque` ; pour `.afficherSeulement(r)` : `r.explication` en légende ;
  - confirmation (`confirmationDialog` unique hors de la `List`, `presenting:` la ligne) : « Mettre « nom » (X) à la Corbeille ? » / « L'espace ne sera libéré qu'en vidant la Corbeille. » ;
  - `messages[id]` affiché sous la ligne concernée.
- [ ] **Step 3 :** `swift build && swift test` — build OK, tests verts.
- [ ] **Step 4 :** commit `feat: onglet explorateur de disque`

---

### Task 6 : Documentation

**Files :** Modify `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` (§6 : troisième onglet, renvoi à la spec du 22 décembre « explorateur ») ; Modify `docs/superpowers/specs/2026-12-22-diagnostic-espace-disque-design.md` (§1 : B livré).

- [ ] **Step 1 :** rédiger. **Step 2 :** commit `docs: onglet explorateur dans la conception generale`
