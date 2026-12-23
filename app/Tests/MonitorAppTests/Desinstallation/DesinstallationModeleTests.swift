import XCTest
@testable import MonitorApp

/// Modele de l'onglet Applications : tout est injecte (racines temporaires,
/// arret, Corbeille, lot Finder). Aucun test ne touche /Applications,
/// ~/Library, la Corbeille, osascript ni un processus.
@MainActor
final class DesinstallationModeleTests: XCTestCase {

    // MARK: - Factices

    /// Corbeille du compte factice : enregistre et supprime l'element de la
    /// racine temporaire (simule son depart), sauf pour les chemins en echec.
    final class CorbeilleFactice: Corbeille, @unchecked Sendable {
        private let verrou = NSLock()
        private var _jetes: [URL] = []
        private let echouePour: Set<String>
        init(echouePour: Set<String> = []) { self.echouePour = echouePour }
        static func normalise(_ url: URL) -> String {
            guard let reel = realpath(url.deletingLastPathComponent().path, nil) else { return url.path }
            defer { free(reel) }
            return String(cString: reel) + "/" + url.lastPathComponent
        }
        var jetes: [URL] { verrou.lock(); defer { verrou.unlock() }; return _jetes }
        func jeter(_ url: URL) throws {
            verrou.lock(); _jetes.append(url); verrou.unlock()
            if echouePour.contains(url.path) || echouePour.contains(Self.normalise(url)) {
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "refus simulé"])
            }
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Lot Finder factice : ne doit jamais etre appele dans ces tests (tout
    /// appartient au compte), il le signale.
    final class LotInterdit: CorbeilleLot, @unchecked Sendable {
        private let verrou = NSLock()
        private var _appels = 0
        var appels: Int { verrou.lock(); defer { verrou.unlock() }; return _appels }
        func jeterLot(_ urls: [URL]) -> Result<Void, EchecLot> {
            verrou.lock(); _appels += 1; verrou.unlock()
            return .failure(.annule)
        }
    }

    /// Compte les appels de `processus` : un par desinstallation lancee.
    final class Compteur: @unchecked Sendable {
        private let verrou = NSLock()
        private var _n = 0
        var n: Int { verrou.lock(); defer { verrou.unlock() }; return _n }
        func incrementer() { verrou.lock(); _n += 1; verrou.unlock() }
    }

    // MARK: - Racines temporaires

    private var base: URL!
    private var applications: URL!
    private var compte: URL!
    private var systeme: URL!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("desinstallation-modele-\(UUID().uuidString)")
        applications = base.appendingPathComponent("Applications")
        compte = base.appendingPathComponent("home")
        systeme = base.appendingPathComponent("racine")
        for d in [applications!, compte!, systeme!] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// Un vrai paquet `.app` minimal, avec un binaire de `octets` octets.
    @discardableResult
    private func paquet(_ nom: String, identifiant: String?, octets: Int = 10) throws -> URL {
        let url = applications.appendingPathComponent("\(nom).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"),
                                                withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleName": nom, "CFBundleShortVersionString": "1.0"]
        if let identifiant { info["CFBundleIdentifier"] = identifiant }
        let donnees = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try donnees.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 1, count: octets).write(to: contents.appendingPathComponent("MacOS/\(nom)"))
        return url
    }

    @discardableResult
    private func trace(_ relatif: String, sous racine: URL, octets: Int = 5) throws -> URL {
        let url = racine.appendingPathComponent(relatif)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 2, count: octets).write(to: url)
        return url
    }

    /// `porte` permet de bloquer la lecture.
    private func inventaire(porte: Porte? = nil) -> InventaireApplications {
        InventaireApplications(racines: [applications], identifiantPropre: nil,
                               lireTeamID: { _ in nil },
                               proprietaire: { _ in porte?.passer(); return getuid() })
    }

    /// Bloque la lecture de l'inventaire (fil detache) tant qu'elle est fermee.
    final class Porte: @unchecked Sendable {
        private let verrou = NSLock()
        private let ouverture = DispatchSemaphore(value: 0)
        private var _fermee = false
        private var _atteinte = false
        var atteinte: Bool { verrou.lock(); defer { verrou.unlock() }; return _atteinte }
        func fermer() { verrou.lock(); _fermee = true; _atteinte = false; verrou.unlock() }
        func ouvrir() {
            verrou.lock(); let etait = _fermee; _fermee = false; verrou.unlock()
            if etait { ouverture.signal() }
        }
        func passer() {
            verrou.lock()
            guard _fermee else { verrou.unlock(); return }
            _atteinte = true
            verrou.unlock()
            ouverture.wait()
        }
    }

    private func recherche() -> RechercheTraces {
        RechercheTraces(racineCompte: compte, racineSysteme: systeme)
    }

    private let sansProcessus = ArretApplication(processus: { [] })

    private func modele(corbeille: CorbeilleFactice = CorbeilleFactice(),
                        lot: LotInterdit = LotInterdit(),
                        arret: ArretApplication? = nil,
                        porte: Porte? = nil,
                        verifier: @escaping @Sendable (URL, String?) -> Bool = { _, _ in true })
        -> DesinstallationModele {
        // Signature reputee verifiee par defaut : ces tests portent sur le
        // modele ; la verification a ses propres tests.
        let r = recherche()
        let d = Desinstalleur(recherche: r, arret: arret ?? sansProcessus, corbeille: corbeille, lot: lot)
        return DesinstallationModele(inventaire: inventaire(porte: porte), rechercheTraces: r,
                                     desinstalleur: d, verifierSignature: verifier)
    }

    /// Chemin normalise par realpath du parent (qui existe encore apres un
    /// deplacement) : le dossier temporaire vit sous /var, lien vers /private/var.
    private func n(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().path
        guard let reel = realpath(parent, nil) else { return url.path }
        defer { free(reel) }
        return String(cString: reel) + "/" + url.lastPathComponent
    }

    private func id(_ nom: String, dans m: DesinstallationModele) throws -> String {
        try XCTUnwrap(m.applications.first { $0.nom == nom }?.id)
    }

    // MARK: - Chargement

    func testChargerListeEtMesureChaqueApp() async throws {
        try paquet("Alpha", identifiant: "com.exemple.alpha")
        try paquet("Beta", identifiant: "com.exemple.beta")
        let m = modele()
        await m.charger()
        XCTAssertEqual(m.applications.map(\.nom), ["Alpha", "Beta"])
        for app in m.applications {
            guard case .octets(let n)? = m.tailles[app.id] else {
                return XCTFail("taille attendue pour \(app.nom), obtenu \(String(describing: m.tailles[app.id]))")
            }
            XCTAssertGreaterThan(n, 0)
        }
    }

    func testListeAfficheeTrieeParTailleEtFiltreeParNom() async throws {
        try paquet("Petite", identifiant: "com.exemple.petite", octets: 10)
        try paquet("Grosse", identifiant: "com.exemple.grosse", octets: 2_000_000)
        try paquet("Moyenne", identifiant: "com.exemple.moyenne", octets: 200_000)
        let m = modele()
        await m.charger()
        XCTAssertEqual(m.applicationsAffichees(filtre: "").map(\.nom), ["Grosse", "Moyenne", "Petite"])
        XCTAssertEqual(m.applicationsAffichees(filtre: "  ").map(\.nom), ["Grosse", "Moyenne", "Petite"])
        XCTAssertEqual(m.applicationsAffichees(filtre: "ETI").map(\.nom), ["Petite"])
        XCTAssertEqual(m.applicationsAffichees(filtre: "o").map(\.nom), ["Grosse", "Moyenne"])
    }

    func testCopiesDuMemeIdentifiantCoteACote() async throws {
        try paquet("Alpha", identifiant: "com.exemple.a", octets: 2_000_000)
        try paquet("Beta", identifiant: "com.exemple.b", octets: 1_000_000)
        // Copie d'Alpha, petite, dans un sous-dossier.
        let sous = applications.appendingPathComponent("Ancien")
        let copie = sous.appendingPathComponent("Zeta.app/Contents")
        try FileManager.default.createDirectory(at: copie, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleName": "Zeta", "CFBundleIdentifier": "com.exemple.a"], format: .xml, options: 0)
        try info.write(to: copie.appendingPathComponent("Info.plist"))
        let m = modele()
        await m.charger()
        XCTAssertEqual(m.applicationsAffichees(filtre: "").map(\.nom), ["Alpha", "Zeta", "Beta"])
    }

    func testChargerNeRessuscitePasUneAppDesinstalleePendantLaLecture() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try paquet("Autre", identifiant: "com.exemple.autre")
        let porte = Porte()
        let m = modele(porte: porte)
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        // Relecture bloquee apres avoir vu les deux paquets sur le disque.
        porte.fermer()
        let relecture = Task { await m.charger() }
        while !porte.atteinte { try await Task.sleep(nanoseconds: 1_000_000) }
        await m.desinstaller()
        XCTAssertFalse(m.applications.contains { $0.id == idApp })
        porte.ouvrir()
        await relecture.value
        XCTAssertEqual(m.applications.map(\.nom), ["Autre"])
        XCTAssertNil(m.tailles[idApp])
    }

    // MARK: - Choix

    func testChoisirCocheLesSuresSeulement() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let sure = try trace("Library/Caches/com.exemple.app/cache.db", sous: compte)
            .deletingLastPathComponent()
        let aVerifier = try trace("Library/Application Support/Exemple", sous: compte)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let r = try XCTUnwrap(m.recherche)
        XCTAssertEqual(Set(r.traces.map(\.url.lastPathComponent)),
                       [sure.lastPathComponent, aVerifier.lastPathComponent])
        let idSure = try XCTUnwrap(r.traces.first { $0.url.lastPathComponent == sure.lastPathComponent }?.id)
        XCTAssertEqual(m.cochees, [idSure])
        // Tailles des traces mesurees ; tailleCochee = app + traces cochees.
        let tailleApp: Int64
        if case .octets(let n)? = m.tailles[try id("Exemple", dans: m)] { tailleApp = n } else {
            return XCTFail("taille de l'app attendue")
        }
        guard case .octets(let tSure)? = m.taillesTraces[idSure] else {
            return XCTFail("taille de la trace sure attendue")
        }
        XCTAssertGreaterThan(tSure, 0)
        XCTAssertEqual(m.tailleCochee, tailleApp + tSure)
        m.cochees = []
        XCTAssertEqual(m.tailleCochee, tailleApp)
    }

    func testTraceSystemeSureNonCocheeEtListeeALaConfirmation() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        try trace("Library/LaunchDaemons/com.exemple.app.plist", sous: systeme)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let r = try XCTUnwrap(m.recherche)
        let sys = try XCTUnwrap(r.traces.first { $0.portee == .systeme })
        XCTAssertEqual(sys.confiance, .sure)
        XCTAssertFalse(m.cochees.contains(sys.id))
        XCTAssertEqual(m.cochees.count, 1)
        XCTAssertTrue(m.cheminsSystemeCoches.isEmpty)
        m.cochees.insert(sys.id)
        XCTAssertEqual(m.cheminsSystemeCoches, ["/Library/LaunchDaemons/com.exemple.app.plist"])
    }

    func testChoisirVerifieLaSignatureDeLAppChoisieSeulement() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try paquet("Autre", identifiant: "com.exemple.autre")
        try paquet("Anonyme", identifiant: nil)
        try trace("Library/Caches/com.exemple.app", sous: compte)
        let appels = Appels()
        let m = modele(verifier: { url, id in appels.noter(url.lastPathComponent, id); return false })
        await m.charger()
        // Le chargement ne verifie rien.
        XCTAssertTrue(appels.recus.isEmpty)
        XCTAssertTrue(m.applications.allSatisfy { !$0.signatureVerifiee })
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        XCTAssertEqual(appels.recus.map(\.0), ["Exemple.app"])
        XCTAssertEqual(appels.recus.map(\.1), ["com.exemple.app"])
        // Non verifiee : la trace sure devient a verifier, rien n'est coche.
        let t = try XCTUnwrap(m.recherche?.traces.first)
        XCTAssertEqual(t.confiance, .aVerifier("signature de l'app non vérifiée"))
        XCTAssertTrue(m.cochees.isEmpty)
        XCTAssertEqual(m.applications.first { $0.id == idApp }?.signatureVerifiee, false)
        // Sans identifiant : le verificateur n'est pas consulte.
        await m.choisir(try id("Anonyme", dans: m))
        XCTAssertEqual(appels.recus.count, 1)
    }

    func testChoisirPoseLaSignatureVerifieeSurLApp() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        let m = modele(verifier: { _, _ in true })
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        XCTAssertEqual(m.applications.first { $0.id == idApp }?.signatureVerifiee, true)
        XCTAssertEqual(m.recherche?.traces.first?.confiance, .sure)
        XCTAssertEqual(m.cochees.count, 1)
    }

    final class Appels: @unchecked Sendable {
        private let verrou = NSLock()
        private var _recus: [(String, String?)] = []
        var recus: [(String, String?)] { verrou.lock(); defer { verrou.unlock() }; return _recus }
        func noter(_ nom: String, _ id: String?) { verrou.lock(); _recus.append((nom, id)); verrou.unlock() }
    }

    func testChoisirUneAutreAppEffaceLaRechercheDeLaPrecedente() async throws {
        try paquet("Alpha", identifiant: "com.exemple.alpha")
        try paquet("Beta", identifiant: "com.exemple.beta")
        try trace("Library/Caches/com.exemple.alpha", sous: compte)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Alpha", dans: m))
        XCTAssertEqual(m.recherche?.traces.count, 1)
        await m.choisir(try id("Beta", dans: m))
        XCTAssertEqual(m.selection, try id("Beta", dans: m))
        XCTAssertEqual(m.recherche?.traces.count, 0)
        XCTAssertTrue(m.cochees.isEmpty)
    }

    // MARK: - Desinstallation

    func testDoubleDesinstallerUnSeulAppel() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        let corbeille = CorbeilleFactice()
        let compteur = Compteur()
        let arret = ArretApplication(processus: { compteur.incrementer(); return [] })
        let m = modele(corbeille: corbeille, arret: arret)
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        async let premier: Void = m.desinstaller()
        async let second: Void = m.desinstaller()
        _ = await (premier, second)
        XCTAssertEqual(compteur.n, 1)
        XCTAssertEqual(corbeille.jetes.filter { n($0) == n(app) }.count, 1)
        XCTAssertFalse(m.enCours)
    }

    func testAppRetireeApresSucces() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        try paquet("Autre", identifiant: "com.exemple.autre")
        let cache = try trace("Library/Caches/com.exemple.app", sous: compte)
        let corbeille = CorbeilleFactice()
        let lot = LotInterdit()
        let m = modele(corbeille: corbeille, lot: lot)
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        await m.desinstaller()
        guard case .bilan(let b)? = m.issue else { return XCTFail("bilan attendu, obtenu \(String(describing: m.issue))") }
        XCTAssertTrue(b.complete)
        XCTAssertEqual(b.deplaces, 2)
        XCTAssertEqual(Set(corbeille.jetes.map(n)), [n(app), n(cache)])
        XCTAssertEqual(lot.appels, 0)
        XCTAssertEqual(m.applications.map(\.nom), ["Autre"])
        XCTAssertNil(m.tailles[idApp])
        XCTAssertEqual(m.appDeIssue?.id, idApp)
        XCTAssertEqual(DesinstallationModele.titre(issue: .bilan(b), nom: "Exemple"),
                       "« Exemple » a été désinstallée.")
    }

    func testDecocheeNestPasDeplacee() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let aVerifier = try trace("Library/Application Support/Exemple", sous: compte)
        let corbeille = CorbeilleFactice()
        let m = modele(corbeille: corbeille)
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        XCTAssertTrue(m.cochees.isEmpty)
        await m.desinstaller()
        XCTAssertFalse(corbeille.jetes.contains { n($0) == n(aVerifier) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: aVerifier.path))
    }

    func testArretRefuseConserveLApp() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        let executable = app.path + "/Contents/MacOS/Exemple"
        let arret = ArretApplication(processus: { [(pid: Int32(4242), chemin: executable)] },
                                     chemin: { _ in nil }, demanderFermeture: { _ in },
                                     echantillon: { _ in nil }, attente: 0, pause: { _ in })
        let corbeille = CorbeilleFactice()
        let m = modele(corbeille: corbeille, arret: arret)
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        await m.desinstaller()
        guard case .arretRefuse? = m.issue else { return XCTFail("refus attendu, obtenu \(String(describing: m.issue))") }
        XCTAssertTrue(corbeille.jetes.isEmpty)
        XCTAssertEqual(m.applications.map(\.id), [idApp])
        XCTAssertEqual(m.selection, idApp)
        XCTAssertNotNil(m.recherche)
        XCTAssertFalse(m.enCours)
    }

    func testAppQuiNAPasPuEtreDeplaceeResteListee() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        let cache = try trace("Library/Caches/com.exemple.app", sous: compte)
        let corbeille = CorbeilleFactice(echouePour: [n(app)])
        let m = modele(corbeille: corbeille)
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        await m.choisir(idApp)
        await m.desinstaller()
        guard case .bilan(let b)? = m.issue else { return XCTFail("bilan attendu") }
        XCTAssertFalse(b.complete)
        // Ruling 11 : l'app est restee, ses traces du compte ne sont pas tentees.
        XCTAssertEqual(b.deplaces, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(m.applications.map(\.id), [idApp])
        XCTAssertNotEqual(DesinstallationModele.titre(issue: .bilan(b), nom: "Exemple"),
                          "« Exemple » a été désinstallée.")
        XCTAssertFalse(DesinstallationModele.titre(issue: .bilan(b), nom: "Exemple").contains("désinstallée"))
        // La recherche est relue : la trace restee est toujours proposee.
        XCTAssertEqual(m.recherche?.traces.map(\.url.path), [cache.path])
        // L'issue reste affichee apres la relecture.
        XCTAssertNotNil(m.issue)
        m.fermerIssue()
        XCTAssertNil(m.issue)
        XCTAssertNil(m.appDeIssue)
    }

    func testDesinstallerSansRechercheDeLaSelectionNeFaitRien() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let corbeille = CorbeilleFactice()
        let compteur = Compteur()
        let arret = ArretApplication(processus: { compteur.incrementer(); return [] })
        let m = modele(corbeille: corbeille, arret: arret)
        await m.charger()
        // Aucune selection.
        await m.desinstaller()
        XCTAssertEqual(compteur.n, 0)
        XCTAssertNil(m.issue)
    }

    func testDesinstallerRefuseSiLaSelectionAChangePendantLaRecherche() async throws {
        try paquet("Alpha", identifiant: "com.exemple.alpha")
        try paquet("Beta", identifiant: "com.exemple.beta")
        try trace("Library/Caches/com.exemple.alpha", sous: compte)
        let corbeille = CorbeilleFactice()
        let compteur = Compteur()
        let arret = ArretApplication(processus: { compteur.incrementer(); return [] })
        let m = modele(corbeille: corbeille, arret: arret)
        await m.charger()
        let alpha = try id("Alpha", dans: m)
        let beta = try id("Beta", dans: m)
        await m.choisir(alpha)
        // Choix de Beta lance mais non termine : la recherche publiee est
        // encore celle d'Alpha (ou aucune), la desinstallation doit refuser.
        let choix = Task { await m.choisir(beta) }
        while m.selection != beta { await Task.yield() }
        await m.desinstaller()
        await choix.value
        XCTAssertEqual(compteur.n, 0)
        XCTAssertTrue(corbeille.jetes.isEmpty)
        XCTAssertNil(m.issue)
        XCTAssertEqual(Set(m.applications.map(\.id)), [alpha, beta])
    }

    func testAppSansIdentifiantNePeutPasEtreDesinstallee() async throws {
        let app = try paquet("Anonyme", identifiant: nil)
        let corbeille = CorbeilleFactice()
        let m = modele(corbeille: corbeille)
        await m.charger()
        let idApp = try id("Anonyme", dans: m)
        XCTAssertFalse(m.peutDesinstaller(idApp))
        await m.choisir(idApp)
        await m.desinstaller()
        XCTAssertTrue(corbeille.jetes.isEmpty)
        XCTAssertNil(m.issue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.path))
    }

    func testChoisirIgnorePendantLaDesinstallation() async throws {
        try paquet("Alpha", identifiant: "com.exemple.alpha")
        try paquet("Beta", identifiant: "com.exemple.beta")
        let m = modele()
        await m.charger()
        let alpha = try id("Alpha", dans: m)
        let beta = try id("Beta", dans: m)
        await m.choisir(alpha)
        let action = Task { await m.desinstaller() }
        while !m.enCours { await Task.yield() }
        await m.choisir(beta)
        XCTAssertEqual(m.selection, alpha)
        await action.value
        // Le choix, lance pendant l'action, n'a rien change a la selection
        // (Alpha, retiree apres succes, n'est plus selectionnee).
        XCTAssertNotEqual(m.selection, beta)
    }

    // MARK: - Textes

    func testTexteConfirmationAccordeEnNombre() {
        XCTAssertEqual(DesinstallationModele.texteConfirmation(nombre: 1, taille: "10 Mo", complete: true),
                       "1 élément (10 Mo) ira à la Corbeille. Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage.")
        XCTAssertEqual(DesinstallationModele.texteConfirmation(nombre: 3, taille: "10 Mo", complete: true),
                       "3 éléments (10 Mo) iront à la Corbeille. Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage.")
        XCTAssertEqual(DesinstallationModele.texteConfirmation(nombre: 3, taille: "10 Mo", complete: false),
                       "3 éléments (au moins 10 Mo) iront à la Corbeille. Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage.")
        XCTAssertEqual(DesinstallationModele.titreConfirmation(nom: "Exemple"), "Désinstaller « Exemple » ?")
        XCTAssertEqual(DesinstallationModele.texteConfirmation(
                           nombre: 3, taille: "10 Mo", complete: true,
                           cheminsSysteme: ["/Applications/X.app", "/Library/LaunchDaemons/com.x.plist"]),
                       "3 éléments (10 Mo) iront à la Corbeille. Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage.\n\n"
                       + "/Applications/X.app\n/Library/LaunchDaemons/com.x.plist")
    }

    func testTitreIssue() {
        XCTAssertEqual(DesinstallationModele.titre(issue: .arretRefuse("x"), nom: "Exemple"),
                       "Désinstallation annulée")
        let incomplet = BilanDesinstallation(deplaces: 1, echecs: [ElementBilan(chemin: "/a", raison: "r")],
                                             redemarrageConseille: false, elementsSystemeDeplaces: false)
        XCTAssertEqual(DesinstallationModele.titre(issue: .bilan(incomplet), nom: "Exemple"),
                       "Désinstallation incomplète")
    }
}
