import XCTest
@testable import MonitorApp

/// Presentation de l'onglet Applications : tout est injecte (racines
/// temporaires, Corbeille factice). Les doublures sont celles des tests du modele.
@MainActor
final class PresentationApplicationsTests: XCTestCase {

    private var base: URL!
    private var applications: URL!
    private var compte: URL!
    private var systeme: URL!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("presentation-applications-\(UUID().uuidString)")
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

    @discardableResult
    private func paquet(_ nom: String, identifiant: String?, octets: Int = 10,
                         dans dossier: URL? = nil, version: String? = "1.0") throws -> URL {
        let url = (dossier ?? applications).appendingPathComponent("\(nom).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"),
                                                withIntermediateDirectories: true)
        var info: [String: Any] = ["CFBundleName": nom]
        if let version { info["CFBundleShortVersionString"] = version }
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

    private func modele(corbeille: DesinstallationModeleTests.CorbeilleFactice = .init(),
                        arret: ArretApplication = ArretApplication(processus: { [] }))
        -> DesinstallationModele {
        let r = RechercheTraces(racineCompte: compte, racineSysteme: systeme)
        let d = Desinstalleur(recherche: r, arret: arret, corbeille: corbeille,
                              lot: DesinstallationModeleTests.LotInterdit())
        let inventaire = InventaireApplications(racines: [applications], identifiantPropre: nil,
                                                lireTeamID: { _ in nil },
                                                proprietaire: { _ in getuid() })
        return DesinstallationModele(inventaire: inventaire, rechercheTraces: r,
                                     desinstalleur: d, verifierSignature: { _, _ in true })
    }

    private func id(_ nom: String, dans m: DesinstallationModele) throws -> String {
        try XCTUnwrap(m.applications.first { $0.nom == nom }?.id)
    }

    // MARK: - Liste

    func testFiltreEtOrdreDeLaListe() async throws {
        try paquet("Petite", identifiant: "com.exemple.petite", octets: 10)
        try paquet("Grosse", identifiant: "com.exemple.grosse", octets: 2_000_000)
        let m = modele()
        await m.charger()
        XCTAssertEqual(PresentationApplications(modele: m, filtre: "").lignes.map(\.nom), ["Grosse", "Petite"])
        XCTAssertEqual(PresentationApplications(modele: m, filtre: "ETI").lignes.map(\.nom), ["Petite"])
        let p = PresentationApplications(modele: m, filtre: "")
        XCTAssertEqual(p.lignes[0].sousTitre, "1.0")
        XCTAssertFalse(p.chargement)
        XCTAssertNil(p.detail)
        XCTAssertNil(p.bilan)
        XCTAssertFalse(p.enCours)
        // Taille ecrite, jamais un chiffre pour une mesure manquante.
        XCTAssertFalse(p.lignes[0].tailleEnCours)
        XCTAssertFalse(p.lignes[0].taille.isEmpty)
    }

    func testLigneSansIdentifiantAttenuee() async throws {
        try paquet("Anonyme", identifiant: nil)
        try paquet("Normale", identifiant: "com.exemple.normale")
        let m = modele()
        await m.charger()
        let p = PresentationApplications(modele: m, filtre: "")
        let anonyme = try XCTUnwrap(p.lignes.first { $0.nom == "Anonyme" })
        XCTAssertTrue(anonyme.attenue)
        XCTAssertEqual(anonyme.sousTitre, "identifiant illisible")
        let normale = try XCTUnwrap(p.lignes.first { $0.nom == "Normale" })
        XCTAssertFalse(normale.attenue)
    }

    func testDossierParentSeulementPourPlusieursCopies() async throws {
        try paquet("Alpha", identifiant: "com.exemple.a", octets: 2_000_000)
        let ancien = applications.appendingPathComponent("Ancien")
        try FileManager.default.createDirectory(at: ancien, withIntermediateDirectories: true)
        try paquet("Zeta", identifiant: "com.exemple.a", dans: ancien)
        try paquet("Seule", identifiant: "com.exemple.seule")
        let m = modele()
        await m.charger()
        let p = PresentationApplications(modele: m, filtre: "")
        XCTAssertNotNil(p.lignes.first { $0.nom == "Alpha" }?.dossierParent)
        XCTAssertEqual(p.lignes.first { $0.nom == "Zeta" }?.dossierParent, String(cString: realpath(ancien.path, nil)))
        XCTAssertNil(p.lignes.first { $0.nom == "Seule" }?.dossierParent)
    }

    func testSansVersionPasDeSousTitre() async throws {
        try paquet("Nue", identifiant: "com.exemple.nue", version: nil)
        let m = modele()
        await m.charger()
        XCTAssertNil(PresentationApplications(modele: m, filtre: "").lignes[0].sousTitre)
    }

    // MARK: - Detail

    func testDetailSectionsEtEtiquettes() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        try trace("Library/Application Support/Exemple", sous: compte)
        try trace("Library/LaunchDaemons/com.exemple.app.plist", sous: systeme)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let p = PresentationApplications(modele: m, filtre: "")
        let d = try XCTUnwrap(p.detail)
        XCTAssertEqual(d.nom, "Exemple")
        XCTAssertEqual(d.ligneIdentite, "1.0 — com.exemple.app")
        XCTAssertFalse(d.rechercheEnCours)
        XCTAssertNil(d.avertissementAutreCopie)
        XCTAssertNil(d.sansTrace)
        XCTAssertEqual(d.compte.count, 2)
        let cache = try XCTUnwrap(d.compte.first { $0.chemin == "~/Library/Caches/com.exemple.app" })
        XCTAssertTrue(cache.coche)
        XCTAssertNil(cache.aVerifier)
        let support = try XCTUnwrap(d.compte.first { $0.chemin == "~/Library/Application Support/Exemple" })
        XCTAssertFalse(support.coche)
        XCTAssertEqual(support.aVerifier, "À vérifier : " + (try aVerifierRaison(m, "Exemple")))
        XCTAssertEqual(d.systeme.map(\.chemin), ["/Library/LaunchDaemons/com.exemple.app.plist"])
        XCTAssertTrue(d.systeme[0].service)
        XCTAssertFalse(d.systeme[0].lien)
        XCTAssertFalse(d.systeme[0].coche)
        XCTAssertEqual(d.systeme[0].cheminComplet, systeme.appendingPathComponent(
            "Library/LaunchDaemons/com.exemple.app.plist").path)
        XCTAssertTrue(d.illisibles.isEmpty)
        XCTAssertFalse(d.boutonAccesComplet)
        XCTAssertTrue(d.peutDesinstaller)
    }

    private func aVerifierRaison(_ m: DesinstallationModele, _ nom: String) throws -> String {
        let t = try XCTUnwrap(m.recherche?.traces.first { $0.url.lastPathComponent == "Exemple" })
        guard case .aVerifier(let raison) = t.confiance else { throw XCTSkip("trace sure") }
        return raison
    }

    func testSansTrace() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertEqual(d.sansTrace, "Aucune trace trouvée : seule l'application ira à la Corbeille.")
    }

    func testAppSansIdentifiantNePeutPasEtreDesinstallee() async throws {
        try paquet("Anonyme", identifiant: nil)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Anonyme", dans: m))
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertFalse(d.peutDesinstaller)
        XCTAssertEqual(d.recapitulatif, "identifiant illisible")
        XCTAssertEqual(d.ligneIdentite, "1.0 — identifiant illisible")
    }

    func testRecapitulatifSingulierPluriel() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        // Attendre les tailles : l'app + 1 trace cochee, mesures completes.
        let p = PresentationApplications(modele: m, filtre: "")
        let d = try XCTUnwrap(p.detail)
        let taille = AffichageTaille.texte(octets: m.tailleCochee)
        XCTAssertTrue(m.tailleCocheeComplete)
        XCTAssertEqual(d.recapitulatif, "2 éléments, " + taille)
        m.cochees = []
        let seul = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertEqual(seul.recapitulatif, "1 élément, " + AffichageTaille.texte(octets: m.tailleCochee))
    }

    func testRecapitulatifAuMoinsQuandUneTailleManque() {
        XCTAssertEqual(PresentationApplications.recapitulatif(nombre: 3, taille: "12 Mo", complete: false),
                       "3 éléments, au moins 12 Mo")
        XCTAssertEqual(PresentationApplications.recapitulatif(nombre: 1, taille: "12 Mo", complete: false),
                       "1 élément, au moins 12 Mo")
        XCTAssertEqual(PresentationApplications.recapitulatif(nombre: 2, taille: "12 Mo", complete: true),
                       "2 éléments, 12 Mo")
    }

    func testRecherchePendantLeChoix() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let m = modele()
        await m.charger()
        let idApp = try id("Exemple", dans: m)
        let tache = Task { await m.choisir(idApp) }
        // Des que la selection est posee, la recherche est en cours ou finie ;
        // la presentation ne doit jamais annoncer des traces avant la recherche.
        while m.selection == nil { await Task.yield() }
        let p = PresentationApplications(modele: m, filtre: "")
        if m.rechercheEnCours {
            let d = try XCTUnwrap(p.detail)
            XCTAssertTrue(d.rechercheEnCours)
            XCTAssertNil(d.recapitulatif)
            XCTAssertNil(d.sansTrace)
        }
        await tache.value
    }

    func testIllisiblesEtAccesComplet() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        // Emplacement du compte dont la lecture est refusee.
        let caches = compte.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: caches.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: caches.path) }
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let r = try XCTUnwrap(m.recherche)
        guard !r.illisibles.isEmpty else { throw XCTSkip("lecture non refusee dans cet environnement") }
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertEqual(d.illisibles.count, r.illisibles.count)
        XCTAssertEqual(d.titreIllisibles, r.illisibles.count > 1 ? "Emplacements illisibles" : "Emplacement illisible")
        XCTAssertEqual(d.noteIllisibles, "Des traces peuvent s'y trouver sans être listées.")
        XCTAssertEqual(d.boutonAccesComplet, r.illisibles.contains(where: \.accesRefuse))
        for (ligne, e) in zip(d.illisibles, r.illisibles) {
            XCTAssertEqual(ligne.chemin, e.chemin)
            XCTAssertEqual(ligne.raison, e.accesRefuse ? "accès refusé par macOS" : "lien non suivi")
        }
    }

    func testAutreCopieInstallee() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app", octets: 1_000_000)
        let ancien = applications.appendingPathComponent("Ancien")
        try FileManager.default.createDirectory(at: ancien, withIntermediateDirectories: true)
        try paquet("Copie", identifiant: "com.exemple.app", dans: ancien)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertEqual(d.avertissementAutreCopie,
                       "Une autre copie de cette app reste installée ; ses réglages sont partagés. "
                       + "Aucune trace n'est cochée.")
    }

    // MARK: - Confirmation

    func testMessageConfirmationExactAvecCheminsSysteme() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        try trace("Library/Caches/com.exemple.app", sous: compte)
        try trace("Library/LaunchDaemons/com.exemple.app.plist", sous: systeme)
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let sys = try XCTUnwrap(m.recherche?.traces.first { $0.portee == .systeme })
        m.cochees.insert(sys.id)
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        XCTAssertEqual(d.titreConfirmation, "Désinstaller « Exemple » ?")
        let taille = AffichageTaille.texte(octets: m.tailleCochee)
        XCTAssertTrue(m.tailleCocheeComplete)
        XCTAssertEqual(d.messageConfirmation,
                       "3 éléments (\(taille)) iront à la Corbeille. "
                       + "Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage."
                       + "\n\n/Library/LaunchDaemons/com.exemple.app.plist")
    }

    func testMessageConfirmationSansCheminSysteme() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        let d = try XCTUnwrap(PresentationApplications(modele: m, filtre: "").detail)
        let taille = AffichageTaille.texte(octets: m.tailleCochee)
        XCTAssertEqual(d.messageConfirmation,
                       "1 élément (\(taille)) ira à la Corbeille. "
                       + "Les éléments système demandent votre mot de passe ; "
                       + "les services restent actifs jusqu'au redémarrage.")
    }

    // MARK: - Bilan

    func testBilanArretRefuse() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        let executable = app.path + "/Contents/MacOS/Exemple"
        let arret = ArretApplication(processus: { [(pid: Int32(4242), chemin: executable)] },
                                     chemin: { _ in nil }, demanderFermeture: { _ in },
                                     echantillon: { _ in nil }, attente: 0, pause: { _ in })
        let m = modele(arret: arret)
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        await m.desinstaller()
        let p = PresentationApplications(modele: m, filtre: "")
        let b = try XCTUnwrap(p.bilan)
        XCTAssertEqual(b.titre, "Désinstallation annulée")
        XCTAssertEqual(b.messages.last, "Rien n'a été déplacé.")
        XCTAssertTrue(b.refus)
        XCTAssertTrue(b.echecs.isEmpty)
        XCTAssertNotNil(p.detail)
    }

    func testBilanIncomplet() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        let normalise = DesinstallationModeleTests.CorbeilleFactice.normalise(app)
        let m = modele(corbeille: .init(echouePour: [normalise]))
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        await m.desinstaller()
        let p = PresentationApplications(modele: m, filtre: "")
        let b = try XCTUnwrap(p.bilan)
        XCTAssertEqual(b.titre, "Désinstallation incomplète")
        XCTAssertFalse(b.refus)
        XCTAssertEqual(b.echecs.count, 1)
        XCTAssertEqual(b.titreEchecs, "Échec")
        XCTAssertFalse(b.echecs[0].raison.isEmpty)
        guard case .bilan(let bilan)? = m.issue else { return XCTFail("bilan attendu") }
        XCTAssertEqual(b.messages, [bilan.message])
        // L'app est restee : le bilan est dans le pied de son detail.
        XCTAssertNotNil(p.detail)
    }

    func testBilanCompletQuandLAppQuitteLaListe() async throws {
        try paquet("Exemple", identifiant: "com.exemple.app")
        let m = modele()
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        await m.desinstaller()
        let p = PresentationApplications(modele: m, filtre: "")
        XCTAssertNil(p.detail)
        let b = try XCTUnwrap(p.bilan)
        XCTAssertEqual(b.titre, "« Exemple » a été désinstallée.")
        XCTAssertTrue(b.echecs.isEmpty)
        XCTAssertFalse(b.refus)
        XCTAssertTrue(p.lignes.isEmpty)
    }

    func testBilanAbsentSiAutreAppSelectionnee() async throws {
        let app = try paquet("Exemple", identifiant: "com.exemple.app")
        try paquet("Autre", identifiant: "com.exemple.autre")
        let normalise = DesinstallationModeleTests.CorbeilleFactice.normalise(app)
        let m = modele(corbeille: .init(echouePour: [normalise]))
        await m.charger()
        await m.choisir(try id("Exemple", dans: m))
        await m.desinstaller()
        XCTAssertNotNil(m.issue)
        await m.choisir(try id("Autre", dans: m))
        XCTAssertNil(PresentationApplications(modele: m, filtre: "").bilan)
    }
}
