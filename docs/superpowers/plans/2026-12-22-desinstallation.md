# Désinstallation complète — plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal :** un onglet « Applications » qui liste les apps installées et les désinstalle avec leurs traces (compte et `/Library`), en les mettant à la Corbeille après confirmation.

**Architecture :** dans `MonitorApp/Desinstallation/` : un inventaire des apps, une recherche de traces pure sur racines injectées, un arrêt des processus de l'app (sur `KillAction`), une Corbeille système par lot via le Finder (script constant, chemins en arguments), un orchestrateur qui revérifie puis déplace et rend un bilan, un modèle `@MainActor`. `MonitorMac` ajoute l'onglet ; `make_app.sh` ajoute `NSAppleEventsUsageDescription`.

**Tech Stack :** Swift 6 strict, SwiftUI, AppKit (`NSRunningApplication`, `NSWorkspace` icône), Security (`SecStaticCode` pour le Team ID), macOS 13, XCTest.

**Spec :** `docs/superpowers/specs/2026-12-22-desinstallation-design.md`

## Global Constraints

- Conventions du dépôt (français, commentaires sans accents, chaînes affichées accentuées).
- Corbeille uniquement ; aucune commande élevée ; `PrivilegedRunner` intouché ; le texte du script Finder est une **constante**, les chemins ne passent que par `argv`.
- Traces : un seul niveau sous les emplacements du §5 ; correspondances exactement celles du §5 et du §9 (sûre / à vérifier), rien d'autre.
- Rien n'est déplacé si un processus de l'app survit ou refuse l'arrêt.
- Revérification de chaque chemin juste avant son déplacement (toujours directement dans un emplacement autorisé, ou l'app choisie ; même nature qu'à la recherche).
- Jamais « désinstallée » si un élément a échoué ; mention du redémarrage si un `.plist` de service a été déplacé ; phrase sur la Corbeille et, pour le système, « videz-la depuis le Finder ».
- Racines (`/Applications`, `~/Applications`, `~`, `/`), Corbeille, Finder, liste des processus, arrêt, Team ID : injectés. Aucun test ne lit le vrai `/Library`, ne déplace un vrai fichier, ne lance `osascript` ni n'arrête un processus.
- Ne jamais toucher ni indexer `app/Tests/MonitorAppTests/SamplerTests.swift` et `app/Tests/MonitorCoreTests/ConcordanceTests.swift`.
- `cd app && swift test` vert à chaque commit.

## Review Focus

1. **Identifiant préfixe d'un autre** (`com.google.Chrome` vs `com.google.Chrome.canary` installé) : les traces de Canary sont « à vérifier », jamais cochées. → Task 2.
2. **Autre copie installée** : toutes les traces décochées + avertissement. → Task 2.
3. **Chemin remplacé par un lien entre la recherche et l'action** : refusé, compté en échec. → Task 5.
4. **Un helper de l'app survit à l'arrêt** : rien n'est déplacé, message de refus. → Task 3.
5. **Lot Finder refusé (autorisation Automation ou mot de passe annulé)** : les éléments du compte restent traités, les éléments système comptés en échec avec la raison, bilan sans « désinstallée ». → Task 5.

---

### Task 1 : Inventaire des applications

**Files :** Create `Sources/MonitorApp/Desinstallation/InventaireApplications.swift` ; Test `Tests/MonitorAppTests/Desinstallation/InventaireApplicationsTests.swift`

**Interfaces — Produces :**
```swift
public struct ApplicationInstallee: Identifiable, Equatable, Sendable {
    public let id: String            // chemin normalise du .app
    public let url: URL
    public let nom: String           // CFBundleDisplayName ?? CFBundleName ?? nom du fichier sans .app
    public let identifiant: String?  // CFBundleIdentifier
    public let version: String?      // CFBundleShortVersionString
    public let teamID: String?
    public let appartientAUtilisateur: Bool   // proprietaire du .app == utilisateur courant
}
public struct InventaireApplications: Sendable {
    public init(racines: [URL] = [URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")],
                identifiantPropre: String? = Bundle.main.bundleIdentifier,
                lireTeamID: @escaping @Sendable (URL) -> String? = InventaireApplications.teamIDReel,
                proprietaire: @escaping @Sendable (URL) -> uid_t? = InventaireApplications.proprietaireReel)
    /// Apps directement sous chaque racine et un niveau de sous-dossier non-.app ; exclut com.apple.* et identifiantPropre ; tri par nom.
    public func lister() -> [ApplicationInstallee]
    public static func teamIDReel(_ url: URL) -> String?     // SecStaticCodeCreateWithPath + kSecCodeInfoTeamIdentifier
    public static func proprietaireReel(_ url: URL) -> uid_t?
}
```
- Lecture de l'`Info.plist` via `Bundle(url:)?.infoDictionary` ; app sans identifiant **gardée** avec `identifiant == nil` (affichée grisée par l'UI).
- [ ] **Step 1 : tests** (racine temporaire, faux `.app` avec `Contents/Info.plist`) : app trouvée avec nom/identifiant/version ; `Utilities/X.app` trouvée ; `Y.app/Contents/Z.app` non listée ; `com.apple.Safari` exclue ; identifiantPropre exclu ; sans `CFBundleIdentifier` → `identifiant == nil` ; `lireTeamID` injecté repris.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: inventaire des applications installees`

---

### Task 2 : Recherche des traces

**Files :** Create `Sources/MonitorApp/Desinstallation/RechercheTraces.swift` ; Test `Tests/MonitorAppTests/Desinstallation/RechercheTracesTests.swift`

**Interfaces — Produces :**
```swift
public enum Portee: Equatable, Sendable { case compte, systeme }
public enum Confiance: Equatable, Sendable { case sure, aVerifier(String) }   // raison affichee
public struct Trace: Identifiable, Equatable, Sendable {
    public let id: String          // chemin normalise
    public let url: URL
    public let emplacement: String // ex. "Library/Caches"
    public let portee: Portee
    public let confiance: Confiance
    public let estService: Bool    // .plist sous LaunchAgents/LaunchDaemons
    public let estLien: Bool
    public let estDossier: Bool
    public var cocheeParDefaut: Bool { confiance == .sure }
}
public struct EmplacementIllisible: Equatable, Sendable { public let chemin: String; public let portee: Portee; public let accesRefuse: Bool }
public struct ResultatRecherche: Equatable, Sendable { public let traces: [Trace]; public let illisibles: [EmplacementIllisible]; public let autreCopieInstallee: Bool }
public struct RechercheTraces: Sendable {
    public static let emplacementsCompte: [String]   // §5, colonne Compte, verbatim
    public static let emplacementsSysteme: [String]  // §5, colonne Systeme, verbatim
    public init(racineCompte: URL, racineSysteme: URL = URL(fileURLWithPath: "/"))
    public func rechercher(pour app: ApplicationInstallee, toutes: [ApplicationInstallee]) -> ResultatRecherche
    /// Le chemin est-il directement (un niveau) dans un emplacement autorise ? Sert aussi a la reverification (Task 5).
    public func estDansUnEmplacement(_ url: URL) -> (portee: Portee, emplacement: String)?
}
```
- Règles (spec §5, §9.1, §9.2, §9.7) : sûre si nom == id, ou commence par `id.`, ou (Group Containers) == `group.id` / commence par `group.id.` ; à vérifier si nom == `app.nom` (« même nom que l'app ») ou (Group Containers) commence par `teamID.` (« conteneur partagé par l'éditeur ») ; une sûre qui correspond aussi (même règle) à l'identifiant **plus long** d'une autre app de `toutes` → à vérifier (« appartient peut-être à <nom> ») ; si une autre entrée de `toutes` a le même identifiant → `autreCopieInstallee` et toutes les confiances deviennent à vérifier (« une autre copie de cette app reste installée »). App sans identifiant → aucune trace sûre.
- Emplacement illisible : `contentsOfDirectory` en échec autre qu'absent → `EmplacementIllisible` (`accesRefuse` via `CheminsEspaceDisque.est`) ; absent → ignoré.
- [ ] **Step 1 : tests** (racines temporaires) : `com.x.app.plist` sûre ; `com.x.apple` (préfixe sans point) ignoré ; `Slack` à vérifier ; `TEAM1.shared` à vérifier ; `group.com.x.app` sûre ; `com.google.Chrome.canary.plist` à vérifier quand Canary est dans `toutes` ; autre copie → tout à vérifier ; `LaunchDaemons/com.x.app.helper.plist` estService portée système ; lien listé estLien ; emplacement en 0o000 → illisible accesRefuse ; deux niveaux (`Caches/foo/com.x.app`) non trouvé ; `estDansUnEmplacement` vrai pour `~/Library/Caches/com.x.app`, faux pour `~/Library/Caches/a/com.x.app` et pour `~/Documents/x`.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: recherche des traces d'une application`

---

### Task 3 : Arrêt des processus de l'app

**Files :** Create `Sources/MonitorApp/Desinstallation/ArretApplication.swift` ; Test `Tests/MonitorAppTests/Desinstallation/ArretApplicationTests.swift`

**Interfaces — Produces :**
```swift
public enum IssueArret: Equatable, Sendable { case aucunProcessus, arretee, refus(String) }   // message affichable
public struct ArretApplication: Sendable {
    public init(processus: @escaping @Sendable () -> [(pid: Int32, chemin: String)] = ArretApplication.processusReels,  // proc_listallpids + proc_pidpath
                demanderFermeture: @escaping @Sendable (Int32) -> Void = ArretApplication.fermetureReelle,              // NSRunningApplication(processIdentifier:)?.terminate()
                echantillon: @escaping @Sendable (Int32) -> ProcessSample? = ArretApplication.echantillonReel,          // ps -p via GuardedProcess, meme forme que l'echantillonneur
                arret: KillAction = .reelle(),
                attente: TimeInterval = 10,
                horloge: @escaping @Sendable () -> Date = Date.init,
                pause: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) })
    /// Synchrone, hors du fil principal. Processus dont le chemin est dans `app.url` (prefixe de composant entier).
    public func arreter(_ app: ApplicationInstallee) -> IssueArret
}
```
- Ordre : liste → aucun ? `.aucunProcessus` ; demande de fermeture au processus dont le chemin est `Contents/MacOS/<exécutable>` (ou au premier) ; attente bornée (sondage toutes les 0,25 s via `pause`, fin par `horloge`) ; restants → `KillAction.arreter(echantillon(pid))` ; un `nil` d'échantillon → déjà parti ; un `.refuse(r)` → `.refus(message de r)` immédiatement ; à la fin, relister : un survivant → `.refus("… est toujours en cours d'exécution.")`.
- Les messages de refus reprennent ceux déjà affichés par `ProcessListView` pour chaque `KillAction.Refus` : extraire une fonction partagée `KillAction.Refus.message` si elle n'existe pas, sans dupliquer.
- [ ] **Step 1 : tests** (tout injecté, horloge et pause factices, `KillAction` construit avec ses dépendances factices comme dans `KillActionTests`) : aucun processus ; fermeture suffit ; helper survivant arrêté par KillAction ; KillAction refuse → `.refus` et aucun autre arrêt ; survivant final → `.refus` ; `/Applications/Slack Helper.app` n'est pas dans `/Applications/Slack.app` (préfixe de composant).
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: arret des processus d'une application`

---

### Task 4 : Corbeille système par le Finder

**Files :** Create `Sources/MonitorApp/Desinstallation/CorbeilleFinder.swift` ; Modify `app/make_app.sh` ; Test `Tests/MonitorAppTests/Desinstallation/CorbeilleFinderTests.swift`

**Interfaces — Produces :**
```swift
public protocol CorbeilleLot: Sendable { func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot> }
public enum EchecLot: Error, Equatable, Sendable { case autorisationRefusee, annule, echec(String) }
public struct CorbeilleFinder: CorbeilleLot {
    static let script: [String]   // lignes -e constantes : on run argv / set lesFichiers to {} / repeat with p in argv / set end of lesFichiers to (POSIX file (p as text)) / end repeat / tell application "Finder" to delete lesFichiers / end run
    public init(executeur: @escaping @Sendable ([String]) -> SortieOutil? = CorbeilleFinder.osascriptReel)   // arguments complets passes a /usr/bin/osascript
    public func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot>
}
```
- Arguments : `script` en `-e`, puis `"--"`? **Non** : osascript passe tout ce qui suit le dernier `-e` comme argv ; les chemins sont ajoutés tels quels. Lot vide → `.success` sans appel.
- Classement de l'échec : stderr contenant `-1743` → `autorisationRefusee` ; `-128` → `annule` ; autre statut ≠ 0 → `echec(première ligne de stderr)` ; `nil` → `echec("osascript introuvable")`. Délai : 120 s / 150 s (le mot de passe peut prendre du temps).
- `make_app.sh` : ajouter `NSAppleEventsUsageDescription` = « Monitor Mac demande au Finder de mettre à la Corbeille les fichiers système d'une application que vous désinstallez. »
- [ ] **Step 1 : tests** : le script ne contient aucun `\(` ni chemin ; les chemins arrivent en fin d'arguments, un par élément, intacts (y compris avec espaces, guillemets, `"; do shell script "rm -rf /"` comme nom) ; classement des trois codes ; lot vide sans appel.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 :** commit `feat: corbeille systeme par le Finder, chemins en arguments`

---

### Task 5 : Désinstalleur

**Files :** Create `Sources/MonitorApp/Desinstallation/Desinstalleur.swift` ; Test `Tests/MonitorAppTests/Desinstallation/DesinstalleurTests.swift`

**Interfaces — Produces :**
```swift
public struct ElementBilan: Equatable, Sendable { public let chemin: String; public let raison: String }
public struct BilanDesinstallation: Equatable, Sendable {
    public let deplaces: Int; public let echecs: [ElementBilan]
    public let redemarrageConseille: Bool; public let elementsSystemeDeplaces: Bool
    public var complete: Bool { echecs.isEmpty }
    public var message: String   // §6.4 + §9.4, accordé en nombre
}
public enum IssueDesinstallation: Equatable, Sendable { case arretRefuse(String), bilan(BilanDesinstallation) }
public struct Desinstalleur: Sendable {
    public init(recherche: RechercheTraces, arret: ArretApplication, corbeille: Corbeille = CorbeilleSysteme(), lot: CorbeilleLot = CorbeilleFinder())
    /// Synchrone, hors du fil principal.
    public func desinstaller(_ app: ApplicationInstallee, traces: [Trace]) -> IssueDesinstallation
}
```
- Étapes : arrêt (refus → `.arretRefuse`, rien déplacé) ; revérification de l'app (`url` existe, est un `.app`, pas un lien) et de chaque trace (`recherche.estDansUnEmplacement(url)` non nil, même `portee`, existe, `estLien`/`estDossier` inchangés) — échec de revérification → `ElementBilan(raison: "a changé depuis la recherche")` ; partition : compte (trace `.compte`, ou l'app si `appartientAUtilisateur`) → `corbeille.jeter` un par un ; système → un seul `lot.jeterLot` ; échec du lot → chaque élément système en échec avec la raison (« autorisation de piloter le Finder refusée », « annulé », message).
- `message` : « L'application et n éléments ont été déplacés dans la Corbeille. » si complet, sinon « n éléments déplacés, m échecs. » ; + « Redémarrez le Mac pour arrêter ses services. » si `redemarrageConseille` ; + « L'espace sera libéré quand vous viderez la Corbeille. » ; + « Pour les éléments système, videz-la depuis le Finder : il demandera votre mot de passe. » si `elementsSystemeDeplaces`.
- [ ] **Step 1 : tests** (racines temporaires, Corbeille et lot factices, arrêt factice) : arrêt refusé → rien appelé ; succès complet → message, compte par Corbeille et système en un lot ; trace remplacée par un lien → échec « a changé » ; lot `.autorisationRefusee` → éléments compte déplacés, système en échec, `complete == false` ; plist de service système déplacé → redémarrage conseillé ; app non possédée → dans le lot.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS + suite complète.
- [ ] **Step 5 :** commit `feat: desinstalleur, reverification et bilan`

---

### Task 6 : Modèle et onglet Applications

**Files :** Create `Sources/MonitorApp/Desinstallation/DesinstallationModele.swift`, `Sources/MonitorMac/ApplicationsView.swift` ; Modify `Sources/MonitorMac/MonitorMacApp.swift` ; Test `Tests/MonitorAppTests/Desinstallation/DesinstallationModeleTests.swift`

**Interfaces — Produces :**
```swift
@MainActor public final class DesinstallationModele: ObservableObject {
    @Published public private(set) var applications: [ApplicationInstallee]
    @Published public private(set) var tailles: [String: MesureOccupe]          // par id d'app
    @Published public private(set) var selection: ApplicationInstallee.ID?
    @Published public private(set) var recherche: ResultatRecherche?
    @Published public var cochees: Set<Trace.ID>
    @Published public private(set) var enCours: Bool
    @Published public private(set) var issue: IssueDesinstallation?
    public init(inventaire: InventaireApplications = .init(), rechercheTraces: RechercheTraces = .init(racineCompte: FileManager.default.homeDirectoryForCurrentUser), desinstalleur: Desinstalleur? = nil)
    public func charger() async            // inventaire + tailles une par une, hors fil principal
    public func choisir(_ id: ApplicationInstallee.ID) async   // recherche hors fil principal ; cochees = traces cocheeParDefaut
    public var tailleCochee: Int64 { get } // app + traces cochees mesurees (MesureurOccupe)
    public func desinstaller() async       // refuse si enCours ; puis issue ; app retiree de la liste si bilan.deplaces > 0 et l'app n'existe plus
}
```
- [ ] **Step 1 : tests** (tout injecté) : `choisir` coche les sûres seulement ; double `desinstaller` → un seul appel ; app retirée après succès ; `issue` `.arretRefuse` conserve l'app.
- [ ] **Step 2 :** échec. **Step 3 :** implémenter. **Step 4 :** PASS.
- [ ] **Step 5 : UI** — quatrième onglet « Applications » (`systemImage: "app.badge.checkmark"`, `Onglet.applications`) : liste (icône `NSWorkspace.shared.icon(forFile:)`, nom, version, taille ou indicateur, grisée sans identifiant) avec recherche par nom ; détail : sections « Votre compte » / « Système », chaque trace avec case, chemin relatif, taille, étiquettes « service », « lien », raison si à vérifier ; avertissement autre copie ; emplacements illisibles avec bouton « Accès complet au disque… » (`EspaceDisqueView.reglagesAccesComplet`) ; bouton « Désinstaller… » → `confirmationDialog` : « Désinstaller « nom » ? » / « n éléments (X) iront à la Corbeille. Les éléments système demandent votre mot de passe ; les services restent actifs jusqu'au redémarrage. » ; pendant l'action indicateur et boutons désactivés ; après : `issue` affichée (refus ou `bilan.message` + liste des échecs). `.task { await modele.charger() }` au premier affichage.
- [ ] **Step 6 :** `swift build && swift test` — vert. Ne pas lancer l'app.
- [ ] **Step 7 :** commit `feat: onglet applications et desinstallation`

---

### Task 7 : Documentation

**Files :** Modify `docs/superpowers/specs/2026-08-17-monitor-mac-gui-design.md` (§6 : quatrième onglet ; §7 : le Finder piloté par `osascript` non élevé, script constant, chemins en arguments — ce n'est pas une élévation ; §12 : autorisation Automation perdue à chaque reconstruction) ; `docs/superpowers/specs/2026-12-22-desinstallation-design.md` (en-tête « validée et livrée »).

- [ ] **Step 1 :** rédiger. **Step 2 :** commit `docs: desinstallation dans la conception generale`
