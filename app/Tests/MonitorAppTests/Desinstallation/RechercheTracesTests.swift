import XCTest
@testable import MonitorApp

final class RechercheTracesTests: XCTestCase {
    private var base: URL!
    private var compte: URL!
    private var systeme: URL!
    private var aRestaurer: [URL] = []

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("traces-\(UUID().uuidString)")
        compte = base.appendingPathComponent("home")
        systeme = base.appendingPathComponent("racine")
        try FileManager.default.createDirectory(at: compte, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: systeme, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for url in aRestaurer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: - Aides

    /// Signature verifiee par defaut : les tests de correspondance portent
    /// sur autre chose (Ruling 8 a ses propres tests).
    private func app(_ identifiant: String?, nom: String = "X", team: String? = nil,
                     chemin: String = "/Applications/X.app", signee: Bool = true) -> ApplicationInstallee {
        ApplicationInstallee(id: chemin, url: URL(fileURLWithPath: chemin), nom: nom,
                             identifiant: identifiant, version: nil, teamID: team,
                             appartientAUtilisateur: true, signatureVerifiee: signee)
    }

    @discardableResult
    private func fichier(_ relatif: String, sous racine: URL? = nil) throws -> URL {
        let url = self.racine(racine).appendingPathComponent(relatif)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    @discardableResult
    private func dossier(_ relatif: String, sous racine: URL? = nil) throws -> URL {
        let url = self.racine(racine).appendingPathComponent(relatif)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func racine(_ r: URL?) -> URL { r ?? compte }

    private func recherche() -> RechercheTraces {
        RechercheTraces(racineCompte: compte, racineSysteme: systeme)
    }

    private func rechercher(_ a: ApplicationInstallee, toutes: [ApplicationInstallee]? = nil) -> ResultatRecherche {
        recherche().rechercher(pour: a, toutes: toutes ?? [a])
    }

    private func trace(_ r: ResultatRecherche, _ nom: String) -> Trace? {
        r.traces.first { $0.url.lastPathComponent == nom }
    }

    // MARK: - Emplacements

    func testEmplacementsVerbatimDuParagraphe5() {
        XCTAssertEqual(RechercheTraces.emplacementsCompte, [
            "Library/Application Support", "Library/Caches", "Library/Preferences",
            "Library/Containers", "Library/Group Containers", "Library/Saved Application State",
            "Library/Logs", "Library/HTTPStorages", "Library/WebKit", "Library/Cookies",
            "Library/LaunchAgents",
        ])
        XCTAssertEqual(RechercheTraces.emplacementsSysteme, [
            "Library/Application Support", "Library/Caches", "Library/Preferences",
            "Library/Logs", "Library/LaunchAgents", "Library/LaunchDaemons",
            "Library/PrivilegedHelperTools",
        ])
    }

    // MARK: - Correspondances

    func testPlistPrefixeParIdentifiantPointSure() throws {
        try fichier("Library/Preferences/com.x.app.plist")
        let r = rechercher(app("com.x.app"))
        let t = try XCTUnwrap(trace(r, "com.x.app.plist"))
        XCTAssertEqual(t.confiance, .sure)
        XCTAssertTrue(t.cocheeParDefaut)
        XCTAssertEqual(t.emplacement, "Library/Preferences")
        XCTAssertEqual(t.portee, .compte)
        XCTAssertFalse(t.estService)
        XCTAssertFalse(t.estLien)
        XCTAssertFalse(t.estDossier)
        XCTAssertFalse(r.autreCopieInstallee)
        XCTAssertTrue(r.illisibles.isEmpty)
    }

    func testNomEgalIdentifiantSureEtDossier() throws {
        try dossier("Library/Caches/com.x.app")
        let t = try XCTUnwrap(trace(rechercher(app("com.x.app")), "com.x.app"))
        XCTAssertEqual(t.confiance, .sure)
        XCTAssertTrue(t.estDossier)
    }

    func testPrefixeSansPointIgnore() throws {
        try dossier("Library/Caches/com.x.apple")
        try fichier("Library/Preferences/com.x.apple.plist")
        try fichier("Library/Preferences/xcom.x.app.plist")
        XCTAssertTrue(rechercher(app("com.x.app")).traces.isEmpty)
    }

    func testCasseExacte() throws {
        try dossier("Library/Caches/COM.X.APP")
        XCTAssertTrue(rechercher(app("com.x.app")).traces.isEmpty)
    }

    func testNomDeLAppAVerifier() throws {
        try dossier("Library/Application Support/Slack")
        try dossier("Library/Application Support/Slack Helper")
        let r = rechercher(app("com.tinyspeck.slackmacgap", nom: "Slack"))
        XCTAssertEqual(r.traces.count, 1)
        let t = try XCTUnwrap(trace(r, "Slack"))
        XCTAssertEqual(t.confiance, .aVerifier("même nom que l'app"))
        XCTAssertFalse(t.cocheeParDefaut)
    }

    func testTeamIDDansGroupContainersAVerifier() throws {
        try dossier("Library/Group Containers/TEAM1.shared")
        try dossier("Library/Application Support/TEAM1.shared")
        try dossier("Library/Group Containers/TEAM1shared")
        let r = rechercher(app("com.x.app", team: "TEAM1"))
        XCTAssertEqual(r.traces.count, 1)
        let t = try XCTUnwrap(trace(r, "TEAM1.shared"))
        XCTAssertEqual(t.emplacement, "Library/Group Containers")
        XCTAssertEqual(t.confiance, .aVerifier("conteneur partagé par l'éditeur"))
    }

    func testGroupIdentifiantSureSeulementDansGroupContainers() throws {
        try dossier("Library/Group Containers/group.com.x.app")
        try dossier("Library/Group Containers/group.com.x.app.partage")
        try dossier("Library/Group Containers/group.com.x.apple")
        try dossier("Library/Caches/group.com.x.app")
        let r = rechercher(app("com.x.app"))
        XCTAssertEqual(Set(r.traces.map(\.url.lastPathComponent)),
                       ["group.com.x.app", "group.com.x.app.partage"])
        XCTAssertTrue(r.traces.allSatisfy { $0.confiance == .sure && $0.emplacement == "Library/Group Containers" })
    }

    func testIdentifiantImbriqueDUneAutreAppAVerifier() throws {
        try fichier("Library/Preferences/com.google.Chrome.plist")
        try fichier("Library/Preferences/com.google.Chrome.canary.plist")
        try dossier("Library/Group Containers/group.com.google.Chrome.canary")
        let chrome = app("com.google.Chrome", nom: "Google Chrome", chemin: "/Applications/Google Chrome.app")
        let canary = app("com.google.Chrome.canary", nom: "Google Chrome Canary",
                         chemin: "/Applications/Google Chrome Canary.app")
        let r = rechercher(chrome, toutes: [chrome, canary])
        XCTAssertEqual(trace(r, "com.google.Chrome.plist")?.confiance, .sure)
        XCTAssertEqual(trace(r, "com.google.Chrome.canary.plist")?.confiance,
                       .aVerifier("appartient peut-être à Google Chrome Canary"))
        XCTAssertEqual(trace(r, "group.com.google.Chrome.canary")?.confiance,
                       .aVerifier("appartient peut-être à Google Chrome Canary"))
        XCTAssertFalse(r.autreCopieInstallee)
        // Sans Canary installee, la meme trace reste sure.
        XCTAssertEqual(trace(rechercher(chrome), "com.google.Chrome.canary.plist")?.confiance, .sure)
    }

    func testIdentifiantPlusCourtDUneAutreAppSansEffet() throws {
        try fichier("Library/Preferences/com.google.Chrome.canary.plist")
        let chrome = app("com.google.Chrome", nom: "Google Chrome", chemin: "/Applications/C.app")
        let canary = app("com.google.Chrome.canary", nom: "Canary", chemin: "/Applications/Canary.app")
        let r = rechercher(canary, toutes: [chrome, canary])
        XCTAssertEqual(trace(r, "com.google.Chrome.canary.plist")?.confiance, .sure)
    }

    func testAutreCopieRendToutAVerifier() throws {
        try fichier("Library/Preferences/com.x.app.plist")
        try dossier("Library/Application Support/X")
        let a = app("com.x.app", nom: "X", chemin: "/Applications/X.app")
        let b = app("com.x.app", nom: "X", chemin: "/Users/u/Applications/X.app")
        let r = rechercher(a, toutes: [a, b])
        XCTAssertTrue(r.autreCopieInstallee)
        XCTAssertEqual(r.traces.count, 2)
        XCTAssertTrue(r.traces.allSatisfy {
            $0.confiance == .aVerifier("une autre copie de cette app reste installée ; ses réglages sont partagés") && !$0.cocheeParDefaut
        })
    }

    // MARK: - Ruling 8 : signature et portee

    func testSignatureNonVerifieeAucuneTraceSure() throws {
        try fichier("Library/Preferences/com.x.app.plist")
        try dossier("Library/Caches/com.x.app")
        try dossier("Library/Group Containers/group.com.x.app")
        try dossier("Library/Caches/com.x.app", sous: systeme)
        let r = rechercher(app("com.x.app", signee: false))
        XCTAssertEqual(r.traces.count, 4)
        XCTAssertTrue(r.traces.allSatisfy {
            $0.confiance == .aVerifier("signature de l'app non vérifiée") && !$0.cocheeParDefaut
        })
    }

    func testPrecedenceDesRaisons() throws {
        try fichier("Library/Preferences/com.x.app.plist")
        // Autre copie avant signature.
        let a = app("com.x.app", chemin: "/Applications/X.app", signee: false)
        let b = app("com.x.app", chemin: "/Users/u/Applications/X.app")
        XCTAssertEqual(trace(rechercher(a, toutes: [a, b]), "com.x.app.plist")?.confiance,
                       .aVerifier("une autre copie de cette app reste installée ; ses réglages sont partagés"))
        // Signature avant identifiant inhabituel.
        try fichier("Library/Preferences/com.x.plist")
        XCTAssertEqual(trace(rechercher(app("com.x", signee: false)), "com.x.plist")?.confiance,
                       .aVerifier("signature de l'app non vérifiée"))
        XCTAssertEqual(trace(rechercher(app("com.x")), "com.x.plist")?.confiance,
                       .aVerifier("identifiant inhabituel"))
        // Signature avant « appartient peut-etre a ».
        try fichier("Library/Preferences/com.x.app.pro.plist")
        let base = app("com.x.app", signee: false)
        let pro = app("com.x.app.pro", nom: "Pro", chemin: "/Applications/Pro.app")
        XCTAssertEqual(trace(rechercher(base, toutes: [base, pro]), "com.x.app.pro.plist")?.confiance,
                       .aVerifier("signature de l'app non vérifiée"))
    }

    func testTraceSystemeSureJamaisCocheeParDefaut() throws {
        try dossier("Library/Caches/com.x.app", sous: systeme)
        try dossier("Library/Caches/com.x.app")
        let r = rechercher(app("com.x.app"))
        let sys = try XCTUnwrap(r.traces.first { $0.portee == .systeme })
        let cpt = try XCTUnwrap(r.traces.first { $0.portee == .compte })
        XCTAssertEqual(sys.confiance, .sure)
        XCTAssertFalse(sys.cocheeParDefaut)
        XCTAssertTrue(cpt.cocheeParDefaut)
    }

    func testAppSansIdentifiantAucuneTraceSure() throws {
        try dossier("Library/Application Support/Nu")
        let r = rechercher(app(nil, nom: "Nu"))
        XCTAssertEqual(r.traces.count, 1)
        XCTAssertFalse(r.traces.contains { $0.confiance == .sure })
    }

    func testIdentifiantVideNeCorrespondPasAuxFichiersPoint() throws {
        try fichier("Library/Caches/.cache")
        XCTAssertTrue(rechercher(app("", nom: "Vide")).traces.isEmpty)
    }

    // MARK: - Portee, services, liens

    func testLaunchDaemonSystemeEstService() throws {
        try fichier("Library/LaunchDaemons/com.x.app.helper.plist", sous: systeme)
        try fichier("Library/PrivilegedHelperTools/com.x.app.helper", sous: systeme)
        let r = rechercher(app("com.x.app"))
        let d = try XCTUnwrap(trace(r, "com.x.app.helper.plist"))
        XCTAssertEqual(d.portee, .systeme)
        XCTAssertEqual(d.emplacement, "Library/LaunchDaemons")
        XCTAssertTrue(d.estService)
        XCTAssertEqual(d.confiance, .sure)
        let h = try XCTUnwrap(trace(r, "com.x.app.helper"))
        XCTAssertEqual(h.portee, .systeme)
        XCTAssertFalse(h.estService)
    }

    func testLaunchAgentCompteEstService() throws {
        try fichier("Library/LaunchAgents/com.x.app.agent.plist")
        let t = try XCTUnwrap(trace(rechercher(app("com.x.app")), "com.x.app.agent.plist"))
        XCTAssertEqual(t.portee, .compte)
        XCTAssertTrue(t.estService)
    }

    func testEmplacementsHorsColonneIgnores() throws {
        // Containers n'est examine que cote compte ; LaunchDaemons que cote systeme.
        try dossier("Library/Containers/com.x.app", sous: systeme)
        try fichier("Library/LaunchDaemons/com.x.app.plist")
        XCTAssertTrue(rechercher(app("com.x.app")).traces.isEmpty)
    }

    func testLienListeCommeLienSansEtreSuivi() throws {
        let cible = try dossier("ailleurs/cible", sous: base)
        try fichier("contenu", sous: cible)
        try dossier("Library/Caches")
        let lien = compte.appendingPathComponent("Library/Caches/com.x.app")
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: cible)
        let t = try XCTUnwrap(trace(rechercher(app("com.x.app")), "com.x.app"))
        XCTAssertTrue(t.estLien)
        XCTAssertFalse(t.estDossier)
        XCTAssertEqual(t.url.lastPathComponent, "com.x.app")
        XCTAssertTrue(t.id.hasSuffix("/Library/Caches/com.x.app"), t.id)
        XCTAssertEqual(t.id, CheminsEspaceDisque.normalise(compte) + "/Library/Caches/com.x.app")
    }

    func testDeuxNiveauxNonTrouve() throws {
        try dossier("Library/Caches/foo/com.x.app")
        XCTAssertTrue(rechercher(app("com.x.app")).traces.isEmpty)
    }

    // MARK: - Illisibles

    func testEmplacementIllisibleAccesRefuse() throws {
        let caches = try dossier("Library/Containers")
        try dossier("Library/Containers/com.x.app")
        try fichier("Library/Preferences/com.x.app.plist")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: caches.path)
        aRestaurer.append(caches)
        let r = rechercher(app("com.x.app"))
        XCTAssertEqual(r.illisibles, [EmplacementIllisible(chemin: caches.path, portee: .compte, accesRefuse: true)])
        XCTAssertEqual(r.traces.map(\.url.lastPathComponent), ["com.x.app.plist"])
    }

    func testEmplacementSystemeIllisibleSignale() throws {
        let logs = try dossier("Library/Logs", sous: systeme)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: logs.path)
        aRestaurer.append(logs)
        let r = rechercher(app("com.x.app"))
        XCTAssertEqual(r.illisibles.map(\.portee), [.systeme])
        XCTAssertEqual(r.illisibles.first?.accesRefuse, true)
    }

    func testEmplacementsAbsentsIgnores() {
        let r = rechercher(app("com.x.app"))
        XCTAssertTrue(r.traces.isEmpty)
        XCTAssertTrue(r.illisibles.isEmpty)
    }

    func testEmplacementLieNonSuivi() throws {
        let vrai = try dossier("vraies-caches", sous: base)
        try dossier("com.x.app", sous: vrai)
        try dossier("Library")
        try FileManager.default.createSymbolicLink(at: compte.appendingPathComponent("Library/Caches"),
                                                   withDestinationURL: vrai)
        let r = rechercher(app("com.x.app"))
        XCTAssertTrue(r.traces.isEmpty)
        XCTAssertEqual(r.illisibles.map(\.accesRefuse), [false])
    }

    func testOrdreCompteAvantSysteme() throws {
        try dossier("Library/Caches/com.x.app", sous: systeme)
        try dossier("Library/Caches/com.x.app")
        let r = rechercher(app("com.x.app"))
        XCTAssertEqual(r.traces.map(\.portee), [.compte, .systeme])
    }

    // MARK: - estDansUnEmplacement

    func testEstDansUnEmplacement() throws {
        let r = recherche()
        let ok = try XCTUnwrap(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/com.x.app")))
        XCTAssertEqual(ok.portee, .compte)
        XCTAssertEqual(ok.emplacement, "Library/Caches")
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/a/com.x.app")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Documents/x")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/../Documents")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/LaunchDaemons/a.plist")))
        let sys = try XCTUnwrap(r.estDansUnEmplacement(systeme.appendingPathComponent("Library/LaunchDaemons/a.plist")))
        XCTAssertEqual(sys.portee, .systeme)
        XCTAssertEqual(sys.emplacement, "Library/LaunchDaemons")
    }

    func testEstDansUnEmplacementAccepteLesIdsNormalises() throws {
        try fichier("Library/Caches/com.x.app")
        let t = try XCTUnwrap(trace(rechercher(app("com.x.app")), "com.x.app"))
        XCTAssertNotNil(recherche().estDansUnEmplacement(URL(fileURLWithPath: t.id)))
        XCTAssertNotNil(recherche().estDansUnEmplacement(t.url))
    }

    func testEstDansUnEmplacementRefuseUneLibraryLiee() throws {
        let fausse = try dossier("fausse", sous: base)
        try dossier("Caches/com.x.app", sous: fausse)
        try FileManager.default.createSymbolicLink(at: compte.appendingPathComponent("Library"),
                                                   withDestinationURL: fausse)
        XCTAssertNil(recherche().estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/com.x.app")))
        XCTAssertTrue(rechercher(app("com.x.app")).traces.isEmpty)
    }

    func testEstDansUnEmplacementAccepteUnElementLie() throws {
        try dossier("Library/Caches")
        let lien = compte.appendingPathComponent("Library/Caches/com.x.app")
        try FileManager.default.createSymbolicLink(atPath: lien.path, withDestinationPath: "/etc")
        XCTAssertNotNil(recherche().estDansUnEmplacement(lien))
    }

    // MARK: - Identifiants inhabituels et Apple

    func testIdentifiantUnComposantJamaisSur() throws {
        try fichier("Library/Preferences/com.foo.plist")
        try dossier("Library/Caches/com")
        let r = rechercher(app("com", nom: "Bizarre"))
        XCTAssertEqual(r.traces.count, 2)
        XCTAssertTrue(r.traces.allSatisfy { $0.confiance == .aVerifier("identifiant inhabituel") })
    }

    func testIdentifiantDeuxComposantsAVerifier() throws {
        try fichier("Library/Preferences/com.google.Chrome.plist")
        try dossier("Library/Group Containers/group.com.google")
        let r = rechercher(app("com.google", nom: "G"))
        XCTAssertEqual(r.traces.count, 2)
        XCTAssertTrue(r.traces.allSatisfy { $0.confiance == .aVerifier("identifiant inhabituel") })
    }

    func testIdentifiantCaracteresInhabituelsAVerifier() throws {
        try fichier("Library/Preferences/com.x.a_b.plist")
        try fichier("Library/Preferences/com..x.plist")
        XCTAssertEqual(trace(rechercher(app("com.x.a_b")), "com.x.a_b.plist")?.confiance,
                       .aVerifier("identifiant inhabituel"))
        XCTAssertEqual(trace(rechercher(app("com..x")), "com..x.plist")?.confiance,
                       .aVerifier("identifiant inhabituel"))
    }

    func testIdentifiantAvecTiretEtChiffresSur() throws {
        try fichier("Library/Preferences/com.x-1.App2.plist")
        XCTAssertEqual(trace(rechercher(app("com.x-1.App2")), "com.x-1.App2.plist")?.confiance, .sure)
    }

    func testEntreesAppleJamaisListees() throws {
        try fichier("Library/Preferences/com.apple.x.plist")
        try fichier("Library/Preferences/COM.Apple.y.plist")
        try dossier("Library/Group Containers/group.com.apple.z")
        try dossier("Library/Caches/com.apple")
        for a in [app("com.apple.x"), app("com.apple"), app("COM.Apple.y"), app(nil, nom: "com.apple"),
                  app("com.x.app", team: "com")] {
            XCTAssertTrue(rechercher(a).traces.isEmpty, "\(a.identifiant ?? a.nom)")
        }
    }

    func testEstDansUnEmplacementRefusePointPoint() throws {
        try dossier("Library/Caches")
        let x = compte.appendingPathComponent("Library/Caches/x")
        try FileManager.default.createSymbolicLink(at: x, withDestinationURL: base)
        let r = recherche()
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/x/../y")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/a/../b")))
        XCTAssertNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/./b")))
        XCTAssertNotNil(r.estDansUnEmplacement(compte.appendingPathComponent("Library/Caches/b")))
    }

    func testServicePlistInsensibleALaCasse() throws {
        try fichier("Library/LaunchAgents/com.x.app.agent.PLIST")
        XCTAssertEqual(trace(rechercher(app("com.x.app")), "com.x.app.agent.PLIST")?.estService, true)
    }
}
