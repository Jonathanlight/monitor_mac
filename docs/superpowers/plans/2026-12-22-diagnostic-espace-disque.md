# Diagnostic d'espace disque — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal :** un onglet « Espace disque » qui mesure un catalogue fixe d'emplacements
du dossier personnel, explique chacun, et le nettoie d'un clic en annonçant
l'espace réellement rendu.

**Architecture :** toute la logique vit dans `MonitorApp`, sous
`Sources/MonitorApp/EspaceDisque/`, avec ses dépendances dangereuses
(système de fichiers, lancement d'outils) injectées. Un modèle `@MainActor`
orchestre mesures et actions ; `MonitorMac` n'ajoute que la vue et l'onglet.
`SuppresseurContenu` remplace `CacheCleaner`, dont il reprend les règles et les
tests.

**Tech Stack :** Swift 6 (concurrence stricte), SwiftUI, macOS 13, XCTest,
SwiftPM. Outils lancés : `xcrun`, `docker`, `uv`, `npm`, `brew`.

**Spec :** `docs/superpowers/specs/2026-12-22-diagnostic-espace-disque-design.md`

## Global Constraints

- macOS 13 minimum, Swift 6, concurrence stricte : tout type traversant un `Task.detached` est `Sendable`.
- Identifiants, commentaires et messages en français, comme le reste du code ; commentaires sans accents dans les sources (convention du dépôt), accents dans les chaînes affichées.
- Aucun chemin hors de `NSHomeDirectory()` ; aucune action ne demande d'élévation ; `PrivilegedRunner` n'est pas touché.
- Mesure = espace alloué (`.totalFileAllocatedSizeKey`), fichiers réguliers seulement.
- Les liens symboliques ne sont jamais suivis, ni à la mesure ni à la suppression.
- Arguments d'outils : constantes, passés en tableau à `Process` via `GuardedProcess`, jamais par une coquille.
- Une mesure absente ne s'affiche jamais comme 0 ; un espace rendu n'est jamais annoncé sans avoir été mesuré (ou imprimé par Docker, §8.2).
- Suppression définitive, pas de Corbeille.
- Aucun test ne supprime hors d'un dossier temporaire ni ne lance de vrai outil ; aucun `sleep` suivi d'une assertion (sondage borné si attente nécessaire, cf. commit 3616b70).
- Commande de test : `cd app && swift test` ; tout doit rester vert à chaque commit.

## Review Focus

1. **Lien symbolique dans un cache pointant hors du cache** (ex. `~/.cache/x -> ~/Documents`) : la mesure ne compte pas la cible, la suppression retire le lien et laisse la cible intacte. → Task 1.
2. **Outil qui échoue ou dépasse son délai en cours d'action** (démon Docker arrêté, `simctl` bloqué) : aucun message de succès ; l'entrée est quand même re-mesurée et l'espace réellement rendu, s'il y en a, est annoncé avec l'échec. → Task 4.
3. **Emplacement disparu entre la mesure et l'action** (supprimé à la main) : rendu = 0 sans erreur, la ligne disparaît à la re-mesure. → Task 4.
4. **Exclusion désignée par un chemin non normalisé** (`/Users/x/Library/Caches/Homebrew/`, `..`, lien) : l'exclusion s'applique quand même. → Task 1.
5. **Clic sur « Nettoyer » ou « Mesurer à nouveau » pendant qu'une mesure ou une action tourne sur la même ligne** : bouton désactivé ; une seconde action ne démarre jamais en parallèle sur la même entrée. → Task 5.

---

## Structure des fichiers

| Fichier | Responsabilité |
|---|---|
| `Sources/MonitorApp/EspaceDisque/Mesure.swift` | `MesureOccupe`, `MesureurOccupe` : place occupée avec exclusions |
| `Sources/MonitorApp/EspaceDisque/SuppresseurContenu.swift` | suppression du contenu d'une racine, avec exclusions |
| `Sources/MonitorApp/EspaceDisque/OutilCommande.swift` | énumération fermée des commandes d'outils, résolution de l'exécutable, protocole `ExecuteurOutil` |
| `Sources/MonitorApp/EspaceDisque/SortiesOutils.swift` | analyseurs purs des sorties `simctl`, `docker`, `brew` |
| `Sources/MonitorApp/EspaceDisque/Catalogue.swift` | `Emplacement`, `ActionNettoyage`, `Risque`, `Catalogue.standard(home:)` |
| `Sources/MonitorApp/EspaceDisque/NettoyeurEspace.swift` | exécute l'action d'une entrée, mesure avant/après, mesures à blanc |
| `Sources/MonitorApp/EspaceDisque/EspaceDisqueModele.swift` | `@MainActor ObservableObject` : lignes, volume, verrous par ligne |
| `Sources/MonitorMac/EspaceDisqueView.swift` | onglet |
| `Sources/MonitorMac/MonitorMacApp.swift` | `TabView` Surveillance / Espace disque |
| `Sources/MonitorMac/ActionBarView.swift` | retrait du bouton « Vider les caches » |
| supprimés : `Sources/MonitorApp/CacheCleaner.swift`, `Tests/MonitorAppTests/CacheCleanerTests.swift` | remplacés par Task 1 |

Tests : `Tests/MonitorAppTests/EspaceDisque/<Type>Tests.swift`, un fichier par type.

---

### Task 1 : Mesure de l'occupé et suppression de contenu, avec exclusions

**Files :**
- Create : `Sources/MonitorApp/EspaceDisque/Mesure.swift`, `Sources/MonitorApp/EspaceDisque/SuppresseurContenu.swift`
- Test : `Tests/MonitorAppTests/EspaceDisque/MesureurOccupeTests.swift`, `Tests/MonitorAppTests/EspaceDisque/SuppresseurContenuTests.swift`

**Interfaces :**
- Produces :
  ```swift
  public enum MesureOccupe: Equatable, Sendable {
      case octets(Int64)   // 0 compris
      case absent          // aucune racine n'existe
      case accesRefuse     // EPERM/EACCES sur une racine (TCC ou droits)
      case illisible       // tout autre echec sur une racine
  }
  public struct MesureurOccupe: Sendable {
      public init()
      public func mesurer(racines: [URL], exclusions: [URL]) -> MesureOccupe
  }
  public struct SuppresseurContenu: Sendable {
      public init()
      /// Rend les octets liberes (avant - apres, mesures). Leve l'erreur
      /// systeme si le contenu d'une racine existante n'a pas pu etre liste.
      @discardableResult
      public func vider(racines: [URL], exclusions: [URL]) throws -> Int64
  }
  ```
- Plusieurs racines : `absent` seulement si toutes sont absentes ; une racine absente parmi d'autres compte 0. Échec global sur une racine (`accesRefuse`/`illisible`) l'emporte sur le total. Échec plus bas dans l'arbre : sauté (règle de `CacheCleaner`, Ruling 32).
- Exclusion : comparer `resolvingSymlinksInPath().standardizedFileURL.path` des deux côtés ; un élément exclu et tout ce qu'il contient sont ignorés par les deux opérations.

- [ ] **Step 1 : porter les tests de `CacheCleanerTests` dans les deux nouveaux fichiers**, en remplaçant `CacheCleaner(racine:)` par `MesureurOccupe().mesurer(racines: [racine], exclusions: [])` / `SuppresseurContenu().vider(racines: [racine], exclusions: [])`. Les attentes `nil` deviennent `.illisible` ou `.accesRefuse` (racine en `0o000` → `.accesRefuse`), `0` sur racine absente devient `.absent` pour la mesure et reste `0` pour `vider`. Reprendre les aides `ecrire(_:octets:)` et `rendreRacineIllisible()`.

- [ ] **Step 2 : ajouter les tests nouveaux**

```swift
func testExclusionIgnoreeALaMesureEtALaSuppression() throws {
    let garde = try ecrire("Homebrew/a.tar.gz", octets: 50_000)
    let parti = try ecrire("autre/b.bin", octets: 20_000)
    let exclu = racine.appendingPathComponent("Homebrew/")   // barre finale volontaire
    XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: [exclu]), .octets(parti))
    XCTAssertEqual(try SuppresseurContenu().vider(racines: [racine], exclusions: [exclu]), parti)
    XCTAssertTrue(FileManager.default.fileExists(atPath: racine.appendingPathComponent("Homebrew/a.tar.gz").path))
    _ = garde
}

func testLienSymboliqueNonSuivi() throws {
    let dehors = FileManager.default.temporaryDirectory.appendingPathComponent("mm_dehors_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dehors) }
    try Data(repeating: 1, count: 80_000).write(to: dehors.appendingPathComponent("precieux"))
    try FileManager.default.createSymbolicLink(at: racine.appendingPathComponent("lien"), withDestinationURL: dehors)
    XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []), .octets(0))
    try SuppresseurContenu().vider(racines: [racine], exclusions: [])
    XCTAssertTrue(FileManager.default.fileExists(atPath: dehors.appendingPathComponent("precieux").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: racine.appendingPathComponent("lien").path))
}

func testPlusieursRacinesDontUneAbsente() throws {
    let n = try ecrire("x", octets: 10_000)
    let absente = racine.appendingPathComponent("nexiste-pas")
    XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine, absente], exclusions: []), .octets(n))
    XCTAssertEqual(MesureurOccupe().mesurer(racines: [absente], exclusions: []), .absent)
}
```

- [ ] **Step 3 : lancer** `swift test --filter 'MesureurOccupeTests|SuppresseurContenuTests'` — attendu : échec de compilation (types absents).
- [ ] **Step 4 : implémenter** les deux types. Mesure : `FileManager.enumerator(at:includingPropertiesForKeys:options:errorHandler:)` sans suivre les liens (l'énumérateur ne les suit pas ; `isRegularFile` exclut le lien lui-même), `skipDescendants()` sur un élément exclu. Suppression : `contentsOfDirectory` de chaque racine, `removeItem` sur chaque élément non exclu ; si une exclusion est *à l'intérieur* d'un élément de premier niveau, descendre dans cet élément au lieu de le supprimer en bloc. Distinguer `accesRefuse` par `CocoaError.fileReadNoPermission` (ou `POSIXError` `EPERM`/`EACCES` sous-jacent).
- [ ] **Step 5 : lancer** la même commande — attendu : PASS.
- [ ] **Step 6 : commit** `feat: mesure et suppression de contenu avec exclusions`

---

### Task 2 : Commandes d'outils et analyseurs de sortie

**Files :**
- Create : `Sources/MonitorApp/EspaceDisque/OutilCommande.swift`, `Sources/MonitorApp/EspaceDisque/SortiesOutils.swift`
- Test : `Tests/MonitorAppTests/EspaceDisque/OutilCommandeTests.swift`, `Tests/MonitorAppTests/EspaceDisque/SortiesOutilsTests.swift`

**Interfaces :**
- Produces :
  ```swift
  public enum OutilCommande: CaseIterable, Sendable {
      case simctlListeIndisponibles   // xcrun simctl list devices unavailable -j
      case simctlSupprimeIndisponibles// xcrun simctl delete unavailable
      case dockerInfo                 // docker info  (le demon repond-il ?)
      case dockerDf                   // docker system df --format {{.Type}}\t{{.Reclaimable}}
      case dockerPrune                // docker system prune -a -f   (JAMAIS --volumes)
      case uvPrune                    // uv cache prune
      case npmNettoie                 // npm cache clean --force
      case brewABlanc                 // brew cleanup -s -n
      case brewNettoie                // brew cleanup -s
      public var executable: String { get }      // "xcrun", "docker", "uv", "npm", "brew"
      public var arguments: [String] { get }
      public var delai: (souple: TimeInterval, dur: TimeInterval) { get }
  }
  public struct SortieOutil: Sendable, Equatable {
      public let sortie: String; public let statut: Int32; public let delaiDepasse: Bool
      public var reussi: Bool { statut == 0 && !delaiDepasse }
  }
  public protocol ExecuteurOutil: Sendable {
      /// nil = executable introuvable ou lancement impossible
      func executer(_ commande: OutilCommande) -> SortieOutil?
      func estInstalle(_ executable: String) -> Bool
  }
  public struct ExecuteurOutilSysteme: ExecuteurOutil {
      public init(home: URL = URL(fileURLWithPath: NSHomeDirectory()))
      static func repertoiresCandidats(home: URL) -> [URL]
  }
  public enum SortiesOutils {
      public static func dossiersSimulateurs(json: Data, racine: URL) -> [URL]
      public static func recuperableDocker(df: String) -> Int64?
      public static func rendParDocker(prune: String) -> Int64?
      public static func recuperableBrew(aBlanc: String) -> Int64?
      static func taille(_ texte: String, base: Double) -> Int64?   // "12.5GB", "512MB", "0B", "1.2kB"
  }
  ```
- Délais (souple/dur, s) : `simctl*` 60/90 sauf `simctlSupprimeIndisponibles` 300/330 ; `dockerInfo` 5/8 ; `dockerDf` 30/40 ; `dockerPrune` 600/630 ; `uvPrune` 300/330 ; `npmNettoie` 120/150 ; `brew*` 120/150.
- `repertoiresCandidats`, dans cet ordre : `/usr/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `home/.local/bin`, `home/.cargo/bin`, `home/.volta/bin`, `/Applications/Docker.app/Contents/Resources/bin`. Premier fichier exécutable trouvé. `ExecuteurOutilSysteme.executer` passe par `GuardedProcess.runDetaille`, sortie décodée en UTF-8, avec un environnement `PATH` composé de ces mêmes répertoires (npm et brew lancent d'autres binaires).
- Bases d'unités : Docker 1000 (`kB`, `MB`, `GB`, `TB`), Homebrew 1024 (`KB`, `MB`, `GB`).

- [ ] **Step 1 : tests de `OutilCommande`**

```swift
func testAucuneCommandeDockerNeTouchAuxVolumes() {
    for c in OutilCommande.allCases where c.executable == "docker" {
        XCTAssertFalse(c.arguments.contains("--volumes"), "\(c)")
    }
}
func testArgumentsSansMetacaracteres() {
    for c in OutilCommande.allCases {
        XCTAssertFalse(c.executable.contains("/"))
        for a in c.arguments { XCTAssertNil(a.rangeOfCharacter(from: CharacterSet(charactersIn: ";|&`$<>\n"))) }
    }
}
func testRepertoiresCandidatsSousHomeOuSysteme() {
    let home = URL(fileURLWithPath: "/Users/test")
    let reps = ExecuteurOutilSysteme.repertoiresCandidats(home: home).map(\.path)
    XCTAssertEqual(reps.first, "/usr/bin")
    XCTAssertTrue(reps.contains("/opt/homebrew/bin"))
    XCTAssertTrue(reps.contains("/Users/test/.local/bin"))
}
```

- [ ] **Step 2 : tests des analyseurs**

```swift
func testDossiersSimulateurs() throws {
    let racine = URL(fileURLWithPath: "/Users/t/Library/Developer/CoreSimulator")
    let json = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-15-0":[
      {"udid":"A","isAvailable":false,"dataPath":"/Users/t/Library/Developer/CoreSimulator/Devices/A/data"},
      {"udid":"B","isAvailable":false,"dataPath":"/tmp/ailleurs/B/data"}]}}
    """.data(using: .utf8)!
    XCTAssertEqual(SortiesOutils.dossiersSimulateurs(json: json, racine: racine).map(\.path),
                   ["/Users/t/Library/Developer/CoreSimulator/Devices/A"])   // B hors racine : ecarte
    XCTAssertEqual(SortiesOutils.dossiersSimulateurs(json: Data("pas du json".utf8), racine: racine), [])
}
func testRecuperableDockerIgnoreLesVolumes() {
    let df = "Images\t8.2GB (78%)\nContainers\t512MB (100%)\nLocal Volumes\t20GB (90%)\nBuild Cache\t1.5GB\n"
    XCTAssertEqual(SortiesOutils.recuperableDocker(df: df), 8_200_000_000 + 512_000_000 + 1_500_000_000)
    XCTAssertNil(SortiesOutils.recuperableDocker(df: ""))
}
func testRendParDocker() {
    XCTAssertEqual(SortiesOutils.rendParDocker(prune: "Deleted Images:\n...\n\nTotal reclaimed space: 3.4GB\n"), 3_400_000_000)
    XCTAssertEqual(SortiesOutils.rendParDocker(prune: "Total reclaimed space: 0B"), 0)
    XCTAssertNil(SortiesOutils.rendParDocker(prune: "Cannot connect to the Docker daemon"))
}
func testRecuperableBrew() {
    let s = "Would remove: /x/a.tar.gz (2.3MB)\n==> This operation would free approximately 1.5GB of disk space.\n"
    XCTAssertEqual(SortiesOutils.recuperableBrew(aBlanc: s), Int64(1.5 * 1024 * 1024 * 1024))
    XCTAssertEqual(SortiesOutils.recuperableBrew(aBlanc: ""), 0)   // brew n'imprime rien quand il n'y a rien
}
```

- [ ] **Step 3 : lancer** `swift test --filter 'OutilCommandeTests|SortiesOutilsTests'` — attendu : échec de compilation.
- [ ] **Step 4 : implémenter.** `dossiersSimulateurs` décode avec `JSONSerialization`, prend `dataPath.deletingLastPathComponent()`, garde ceux dont le chemin normalisé commence par `racine.path + "/"`. `recuperableDocker` : une ligne par type, colonne 2 avant l'espace, somme hors `Local Volumes` ; `nil` si aucune ligne lue.
- [ ] **Step 5 : lancer** — attendu : PASS.
- [ ] **Step 6 : commit** `feat: commandes d'outils de nettoyage et analyse de leurs sorties`

---

### Task 3 : Catalogue

**Files :**
- Create : `Sources/MonitorApp/EspaceDisque/Catalogue.swift`
- Test : `Tests/MonitorAppTests/EspaceDisque/CatalogueTests.swift`

**Interfaces :**
- Consumes : `OutilCommande` (Task 2).
- Produces :
  ```swift
  public enum Risque: Sendable { case sur, aVerifier, lectureSeule }
  public enum ActionNettoyage: Sendable, Equatable {
      case supprimerContenu
      case outil(OutilCommande)
      case afficherDansFinder
  }
  public enum MesureABlanc: Sendable, Equatable { case simulateurs, docker, brew }
  public struct Emplacement: Identifiable, Equatable, Sendable {   // == par id
      public let id: String
      public let libelle: String
      public let explication: String        // ce que c'est + ce que coute la suppression
      public let racines: [URL]
      public let exclusions: [URL]
      public let action: ActionNettoyage
      public let risque: Risque
      public let aBlanc: MesureABlanc?
      public let partiel: Bool              // l'action ne rend qu'une partie et rien ne le mesure a blanc (uv)
      public let outilRequis: String?       // executable a trouver pour proposer l'entree
  }
  public enum Catalogue {
      public static func standard(home: URL) -> [Emplacement]
  }
  ```
- Contenu exact (id → racines, exclusions, action, risque, aBlanc, partiel, outilRequis) — chemins relatifs à `home` :

| id | racines | exclusions | action | risque | aBlanc | partiel | outil |
|---|---|---|---|---|---|---|---|
| `simulateurs` | `Library/Developer/CoreSimulator` | — | `.outil(.simctlSupprimeIndisponibles)` | sur | simulateurs | non | xcrun |
| `deriveesXcode` | `Library/Developer/Xcode/DerivedData` | — | supprimerContenu | sur | — | non | — |
| `docker` | `Library/Containers/com.docker.docker` | — | `.outil(.dockerPrune)` | aVerifier | docker | non | docker |
| `uv` | `.cache/uv` | — | `.outil(.uvPrune)` | sur | — | **oui** | uv |
| `npm` | `.npm` | — | `.outil(.npmNettoie)` | sur | — | non | npm |
| `homebrew` | `Library/Caches/Homebrew` | — | `.outil(.brewNettoie)` | sur | brew | non | brew |
| `cachesOutils` | `.cache` | `.cache/uv` | supprimerContenu | sur | — | non | — |
| `cachesApplications` | `Library/Caches` | `Library/Caches/Homebrew` | supprimerContenu | sur | — | non | — |
| `journaux` | `Library/Logs` | — | supprimerContenu | sur | — | non | — |
| `corbeille` | `.Trash` | — | supprimerContenu | aVerifier | — | non | — |
| `telechargements` | `Downloads` | — | afficherDansFinder | lectureSeule | — | non | — |

Libellés et explications : ceux du §4 de la spec, rédaction libre ; l'explication de `docker` dit que les volumes sont conservés et que `Docker.raw` ne rétrécit pas tout de suite ; celle de `simulateurs` dit que les simulateurs utilisés restent.

- [ ] **Step 1 : tests**

```swift
func testToutSousHome() {
    let home = URL(fileURLWithPath: "/Users/test")
    for e in Catalogue.standard(home: home) {
        for u in e.racines + e.exclusions { XCTAssertTrue(u.standardizedFileURL.path.hasPrefix("/Users/test/"), e.id) }
    }
}
func testIdentifiantsUniquesEtListeAttendue() {
    let ids = Catalogue.standard(home: URL(fileURLWithPath: "/Users/test")).map(\.id)
    XCTAssertEqual(Set(ids).count, ids.count)
    XCTAssertEqual(Set(ids), ["simulateurs","deriveesXcode","docker","uv","npm","homebrew",
                              "cachesOutils","cachesApplications","journaux","corbeille","telechargements"])
}
func testTelechargementsJamaisSupprimes() {
    let t = Catalogue.standard(home: URL(fileURLWithPath: "/Users/test")).first { $0.id == "telechargements" }!
    XCTAssertEqual(t.action, .afficherDansFinder)
}
func testExclusionsCroisees() {
    let c = Dictionary(uniqueKeysWithValues: Catalogue.standard(home: URL(fileURLWithPath: "/Users/test")).map { ($0.id, $0) })
    XCTAssertEqual(c["cachesOutils"]!.exclusions, c["uv"]!.racines)
    XCTAssertEqual(c["cachesApplications"]!.exclusions, c["homebrew"]!.racines)
}
```

- [ ] **Step 2 : lancer** `swift test --filter CatalogueTests` — attendu : échec de compilation.
- [ ] **Step 3 : implémenter** `Catalogue.standard(home:)` selon le tableau.
- [ ] **Step 4 : lancer** — attendu : PASS.
- [ ] **Step 5 : commit** `feat: catalogue des emplacements d'espace disque`

---

### Task 4 : NettoyeurEspace — mesures à blanc, actions, espace rendu

**Files :**
- Create : `Sources/MonitorApp/EspaceDisque/NettoyeurEspace.swift`
- Test : `Tests/MonitorAppTests/EspaceDisque/NettoyeurEspaceTests.swift`, `Tests/MonitorAppTests/EspaceDisque/Factices.swift` — `final class ExecuteurOutilFactice: ExecuteurOutil, @unchecked Sendable`, état protégé par `NSLock` : `reponses: [OutilCommande: SortieOutil]`, `installes: Set<String>` (défaut : tous), `recues: [OutilCommande]`, `avantRetour: (() -> Void)?` appelé avant de rendre la réponse, et `bloquer()` / `liberer()` (un `DispatchSemaphore` attendu dans `executer` quand bloqué), utilisés par la tâche suivante

**Interfaces :**
- Consumes : Tasks 1 à 3.
- Produces :
  ```swift
  public struct EspaceVolume: Equatable, Sendable { public let libre: Int64; public let total: Int64 }
  public enum ResultatNettoyage: Equatable, Sendable {
      case rendu(octets: Int64)                     // avant - apres, mesure
      case renduParDocker(octets: Int64)            // chiffre imprime par docker (spec 8.2)
      case echec(message: String, renduMesure: Int64) // outil en echec/delai ; ce qui a quand meme ete rendu
  }
  public struct NettoyeurEspace: Sendable {
      public init(executeur: ExecuteurOutil = ExecuteurOutilSysteme(),
                  mesureur: MesureurOccupe = MesureurOccupe(),
                  suppresseur: SuppresseurContenu = SuppresseurContenu(),
                  home: URL = URL(fileURLWithPath: NSHomeDirectory()))
      /// false si une racine n'existe pas toutes, ou si l'outil requis est introuvable,
      /// ou (docker) si `dockerInfo` echoue.
      public func estProposable(_ e: Emplacement) -> Bool
      public func occupe(_ e: Emplacement) -> MesureOccupe
      /// nil = pas de mesure a blanc pour cette entree, ou mesure a blanc en echec
      public func recuperable(_ e: Emplacement) -> Int64?
      public func nettoyer(_ e: Emplacement) throws -> ResultatNettoyage
      public func espaceVolume() -> EspaceVolume?
  }
  ```
- `recuperable` : `.simulateurs` → somme `mesurer` des dossiers rendus par `dossiersSimulateurs` (sortie de `simctlListeIndisponibles`, racine = `e.racines[0]`) ; `.docker` → `recuperableDocker(df:)` ; `.brew` → `recuperableBrew(aBlanc:)`. Outil en échec → `nil`.
- `nettoyer` : `afficherDansFinder` → `preconditionFailure` (la vue ne l'appelle jamais ainsi ; elle utilise `NSWorkspace`). `supprimerContenu` → `.rendu(suppresseur.vider(...))` (lève si racine illisible). `outil(c)` → mesure avant, exécute, mesure après ; Docker réussi → `.renduParDocker(rendParDocker(prune:) ?? 0)` ; tout outil en échec, délai dépassé ou introuvable → `.echec(message:renduMesure: max(0, avant − après))` ; sinon `.rendu(max(0, avant − après))`. Une mesure avant ou après non `.octets` compte 0.
- `espaceVolume` : `home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])`.

- [ ] **Step 1 : tests** (racine temporaire comme Task 1 ; `Emplacement` construits à la main dans le test)

```swift
func testOutilEnEchecNAnnoncePasDeSucces() throws {
    let e = emplacement(action: .outil(.uvPrune), outil: "uv")
    executeur.reponses[.uvPrune] = SortieOutil(sortie: "", statut: 1, delaiDepasse: false)
    XCTAssertEqual(try nettoyeur.nettoyer(e), .echec(message: "uv cache prune a échoué (statut 1).", renduMesure: 0))
}
func testOutilQuiDepasseSonDelaiMaisARenduDeLEspace() throws {
    let n = try ecrire("blob", octets: 40_000)
    let e = emplacement(action: .outil(.uvPrune), outil: "uv")
    executeur.avantRetour = { try? FileManager.default.removeItem(at: self.racine.appendingPathComponent("blob")) }
    executeur.reponses[.uvPrune] = SortieOutil(sortie: "", statut: 15, delaiDepasse: true)
    guard case .echec(_, let rendu) = try nettoyeur.nettoyer(e) else { return XCTFail() }
    XCTAssertEqual(rendu, n)
}
func testDockerAnnonceLeChiffreDeDocker() throws {
    let e = emplacement(action: .outil(.dockerPrune), outil: "docker")
    executeur.reponses[.dockerPrune] = SortieOutil(sortie: "Total reclaimed space: 2GB", statut: 0, delaiDepasse: false)
    XCTAssertEqual(try nettoyeur.nettoyer(e), .renduParDocker(octets: 2_000_000_000))
}
func testEmplacementDisparuAvantLAction() throws {
    let e = emplacement(racines: [racine.appendingPathComponent("parti")], action: .supprimerContenu)
    XCTAssertEqual(try nettoyeur.nettoyer(e), .rendu(octets: 0))
}
func testDockerNonProposableSiLeDemonNeRepondPas() {
    executeur.installes = ["docker"]
    executeur.reponses[.dockerInfo] = SortieOutil(sortie: "", statut: 1, delaiDepasse: false)
    XCTAssertFalse(nettoyeur.estProposable(emplacement(action: .outil(.dockerPrune), outil: "docker")))
}
func testOutilAbsentNonProposable() {
    executeur.installes = []
    XCTAssertFalse(nettoyeur.estProposable(emplacement(action: .outil(.npmNettoie), outil: "npm")))
}
func testRecuperableSimulateursMesureLesSeulsIndisponibles() throws {
    let a = try ecrire("Devices/A/data/f", octets: 30_000)
    _ = try ecrire("Devices/B/data/f", octets: 90_000)
    executeur.reponses[.simctlListeIndisponibles] = SortieOutil(
        sortie: #"{"devices":{"r":[{"dataPath":"\#(racine.path)/Devices/A/data"}]}}"#, statut: 0, delaiDepasse: false)
    XCTAssertEqual(nettoyeur.recuperable(emplacement(action: .outil(.simctlSupprimeIndisponibles), aBlanc: .simulateurs)), a)
}
```

- [ ] **Step 2 : lancer** `swift test --filter NettoyeurEspaceTests` — attendu : échec de compilation.
- [ ] **Step 3 : implémenter** `NettoyeurEspace` et `EspaceVolume`. Messages d'échec : `"<executable> <arguments joints> a échoué (statut N)."`, `"… n'a pas répondu à temps."`, `"… est introuvable."`.
- [ ] **Step 4 : lancer** — attendu : PASS.
- [ ] **Step 5 : commit** `feat: nettoyeur d'espace, mesures a blanc et espace rendu`

---

### Task 5 : EspaceDisqueModele

**Files :**
- Create : `Sources/MonitorApp/EspaceDisque/EspaceDisqueModele.swift`
- Test : `Tests/MonitorAppTests/EspaceDisque/EspaceDisqueModeleTests.swift` (réutilise `Factices.swift` de la tâche 4)

**Interfaces :**
- Consumes : `NettoyeurEspace`, `Catalogue`, `Emplacement`.
- Produces :
  ```swift
  @MainActor public final class EspaceDisqueModele: ObservableObject {
      public struct Ligne: Identifiable, Equatable {
          public let emplacement: Emplacement    // id = emplacement.id
          public var occupe: MesureOccupe?       // nil = mesure en cours
          public var recuperable: Int64?
          public var actionEnCours: Bool
          public var message: String?
          public var occupeEnOctets: Int64 { … } // 0 si non mesure, pour le tri seulement
      }
      @Published public private(set) var lignes: [Ligne]          // triees par occupe decroissant, non mesurees en fin
      @Published public private(set) var volume: EspaceVolume?
      @Published public private(set) var noteVolume: String?
      public init(nettoyeur: NettoyeurEspace = NettoyeurEspace(), catalogue: [Emplacement])
      public func mesurerTout() async        // annule la mesure precedente
      public func nettoyer(_ id: Emplacement.ID) async
      public func peutNettoyer(_ id: Emplacement.ID) -> Bool  // mesuree, pas d'action en cours, action != afficherDansFinder, occupe > 0
  }
  ```
- `mesurerTout` : filtre `estProposable` hors du fil principal, puis une tâche détachée par ligne (`occupe` puis `recuperable`), chaque résultat publié dès qu'il arrive ; lignes dont `occupe` revient `.absent` retirées. Une nouvelle `mesurerTout` annule le `Task` précédent (garder la poignée).
- `nettoyer` : no-op si `!peutNettoyer` ; `actionEnCours = true` ; lit `volume` avant ; exécute hors du fil principal ; message selon `ResultatNettoyage` (« 6,1 Go libérés. », « 2 Go rendus à l'intérieur de Docker ; le fichier Docker.raw ne rétrécit pas tout de suite. », « <message> — 1,2 Go ont quand même été libérés. » ou « <message> » si rendu = 0) ; re-mesure la ligne ; relit le volume ; si `volumeApres.libre − volumeAvant.libre < rendu / 2`, `noteVolume = "L'espace libre du disque a moins augmenté que l'espace libéré : macOS peut le retenir un moment (instantanés locaux, espace purgeable)."`.
- Formatage : `ByteCountFormatter`, `countStyle: .file`.

- [ ] **Step 1 : tests**

```swift
func testDeuxClicsNeLancentQuUneAction() async throws {
    executeur.bloquer()
    await modele.mesurerTout()
    async let a: Void = modele.nettoyer("uv")
    try await sonder { self.modele.lignes.first { $0.id == "uv" }!.actionEnCours }
    XCTAssertFalse(modele.peutNettoyer("uv"))
    await modele.nettoyer("uv")            // ignore
    executeur.liberer()
    await a
    XCTAssertEqual(executeur.recues.filter { $0 == .uvPrune }.count, 1)
}
func testLignesTrieesParTailleEtAbsentesRetirees() async throws { … }   // trois emplacements temporaires de 10k, 50k et absent → ordre [50k, 10k]
func testTelechargementsNeSeNettoientPas() async { … }                // peutNettoyer == false
func testMessageEchecAvecRenduPartiel() async throws { … }            // reprend le scenario delai depasse de Task 5, message contient "ont quand même été libérés"
```
`sonder` : boucle bornée (≤ 2 s, pas de 10 ms) qui rend dès que la condition est vraie, échoue sinon — même aide que dans `SamplerTests`, à extraire si elle y est privée.

- [ ] **Step 2 : lancer** `swift test --filter EspaceDisqueModeleTests` — attendu : échec de compilation.
- [ ] **Step 3 : implémenter.**
- [ ] **Step 4 : lancer** — attendu : PASS, puis `swift test` complet vert.
- [ ] **Step 5 : commit** `feat: modele de l'onglet espace disque`

---

### Task 6 : Interface — onglet, retrait du bouton de vidage, suppression de CacheCleaner

**Files :**
- Create : `Sources/MonitorMac/EspaceDisqueView.swift`
- Modify : `Sources/MonitorMac/MonitorMacApp.swift` (`ContentView`), `Sources/MonitorMac/ActionBarView.swift`
- Delete : `Sources/MonitorApp/CacheCleaner.swift`, `Tests/MonitorAppTests/CacheCleanerTests.swift`

**Interfaces :**
- Consumes : `EspaceDisqueModele` (Task 5), `Catalogue.standard(home:)`.

- [ ] **Step 1 : `ContentView`** enveloppe le contenu actuel, inchangé, dans un `TabView` : onglet « Surveillance » (`systemImage: "gauge"`) et « Espace disque » (`"internaldrive"`). Le `EspaceDisqueModele` est un `@StateObject` de `MonitorMacApp`, construit avec `Catalogue.standard(home: URL(fileURLWithPath: NSHomeDirectory()))`, passé à la vue.
- [ ] **Step 2 : `EspaceDisqueView`** selon le croquis du §6 de la spec : en tête, nom du volume, `ProgressView(value:)` libre/total et « X libres » ; puis `List` des lignes : libellé, explication en `.caption`, taille occupée (ou `ProgressView().controlSize(.small)` si `occupe == nil`), « récupérable : X » si connu, « une partie seulement » si `partiel`, pastille de risque, bouton « Nettoyer » (désactivé si `!peutNettoyer`) avec `confirmationDialog` qui reprend l'explication et le récupérable, ou bouton « Afficher » (`NSWorkspace.shared.activateFileViewerSelecting`). `.accesRefuse` → « Accès refusé par macOS » + bouton qui ouvre `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`. `.illisible` → « Taille inconnue ». `noteVolume` sous l'en-tête. Bouton « Mesurer à nouveau ». `.task { await modele.mesurerTout() }` au premier affichage seulement.
- [ ] **Step 3 : `ActionBarView`** : retirer le bouton « Vider les caches », son état (`MesureEspace`, `espaceRecuperable`, `mesureEnCours`, `confirmationVidage`, `vidageEnCours`), `mesurerEspace()`, `lancerVidage()`, le paramètre `nettoyeur` ; mettre à jour le commentaire d'en-tête (deux actions → une, et pourquoi : spec 2026-12-22 §8.3).
- [ ] **Step 4 : supprimer** `CacheCleaner.swift` et `CacheCleanerTests.swift` ; `grep -rn CacheCleaner Sources Tests` — attendu : aucune occurrence hors commentaires historiques.
- [ ] **Step 5 : lancer** `swift build && swift test` — attendu : build OK, tous les tests verts.
- [ ] **Step 6 : vérification manuelle** `./make_app.sh && open "Monitor Mac.app"` : l'onglet s'ouvre, les lignes se remplissent une à une, Téléchargements n'a que « Afficher », Docker absent si Docker Desktop est fermé. Ne rien nettoyer pendant cette vérification sans accord de l'utilisateur.
- [ ] **Step 7 : commit** `feat: onglet espace disque ; retrait du vidage de caches de la barre d'actions`

---

### Task 7 : Documentation

**Files :**
- Modify : `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` (§6 Interface : deuxième onglet ; §12 Limites : autorisation « Accès complet au disque » perdue à chaque reconstruction, signature ad hoc)

- [ ] **Step 1 : rédiger** les deux ajouts, chacun renvoyant à la spec du 22 décembre.
- [ ] **Step 2 : commit** `docs: onglet espace disque dans la conception generale`
