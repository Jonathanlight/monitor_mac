import XCTest
@testable import MonitorApp

/// Collecte thread-safe des evenements emis par le parcoureur.
private final class Collecteur: @unchecked Sendable {
    private let verrou = NSLock()
    private var liste: [EvenementParcours] = []
    func ajouter(_ e: EvenementParcours) { verrou.lock(); liste.append(e); verrou.unlock() }
    var evenements: [EvenementParcours] { verrou.lock(); defer { verrou.unlock() }; return liste }
}

/// Horloge factice : chaque lecture avance de `pas`.
private final class HorlogeFactice: @unchecked Sendable {
    private let verrou = NSLock()
    private var courant = ContinuousClock.now
    private let pas: Duration
    init(pas: Duration) { self.pas = pas }
    func lire() -> ContinuousClock.Instant {
        verrou.lock(); defer { verrou.unlock() }
        let t = courant
        courant = courant.advanced(by: pas)
        return t
    }
}

final class ParcoureurTests: XCTestCase {
    private var racine: URL!
    private var externe: URL!
    private var aRestaurer: [URL] = []

    override func setUpWithError() throws {
        let tmp = FileManager.default.temporaryDirectory
        racine = tmp.appendingPathComponent("ParcoureurTests-\(UUID().uuidString)")
        externe = tmp.appendingPathComponent("ParcoureurTests-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for u in aRestaurer { chmod(u.path, 0o755) }
        aRestaurer = []
        try? FileManager.default.removeItem(at: racine)
        try? FileManager.default.removeItem(at: externe)
    }

    // MARK: - Aides

    private func ecrire(_ chemin: String, _ octets: Int, dans base: URL? = nil) throws {
        let u = (base ?? racine).appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: octets).write(to: u)
    }

    private func dossier(_ chemin: String) throws {
        try FileManager.default.createDirectory(at: racine.appendingPathComponent(chemin),
                                                withIntermediateDirectories: true)
    }

    private func parcourir(jeton: JetonAnnulation = JetonAnnulation(),
                           horloge: HorlogeFactice? = nil,
                           evenement: @escaping @Sendable (EvenementParcours) -> Void = { _ in }) -> Noeud {
        let p: Parcoureur
        if let horloge {
            p = Parcoureur(racine: racine, seuil: 10_000, horloge: { horloge.lire() })
        } else {
            p = Parcoureur(racine: racine, seuil: 10_000)
        }
        return p.parcourir(jeton: jeton, evenement: evenement)
    }

    private func enfant(_ n: Noeud?, _ nom: String) -> Noeud? {
        n?.enfants.first { $0.nom == nom }
    }

    private func termines(_ evts: [EvenementParcours]) -> [(Noeud, Int, Int)] {
        evts.compactMap { if case let .enfantTermine(n, t, tot) = $0 { return (n, t, tot) }; return nil }
    }

    private func courants(_ evts: [EvenementParcours]) -> [String] {
        evts.compactMap { if case let .dossierCourant(c) = $0 { return c }; return nil }
    }

    // MARK: - Scenarios du plan

    func testElagageSousLeSeuil() throws {
        try ecrire("gros.bin", 50_000); try ecrire("p1", 100); try ecrire("p2", 100); try ecrire("dos/petit", 100)
        let r = parcourir()
        XCTAssertEqual(r.etat, .complet)
        XCTAssertFalse(r.minimum)
        XCTAssertEqual(r.enfants.count, 2)
        XCTAssertEqual(r.enfants[0].nom, "gros.bin")
        XCTAssertEqual(r.enfants[0].genre, .fichier)
        XCTAssertEqual(r.enfants[1].genre, .autres(nombre: 3))      // p1, p2, dos (dossier sous le seuil)
        XCTAssertEqual(r.enfants[1].id, r.id + "#autres")
        XCTAssertEqual(r.enfants[1].nom, "Autres éléments")
        XCTAssertTrue(r.enfants[1].enfants.isEmpty)
        XCTAssertGreaterThan(r.enfants[1].taille, 0)
        XCTAssertEqual(r.taille, r.enfants[0].taille + r.enfants[1].taille)
        XCTAssertEqual(r.id, CheminsEspaceDisque.normalise(racine))
        XCTAssertEqual(r.enfants[0].id, r.id + "/gros.bin")
    }

    func testDossierAuDessusDuSeuilGardeAvecSesEnfantsElagues() throws {
        try ecrire("dos/gros", 50_000); try ecrire("dos/petit", 100)
        let r = parcourir()
        let d = try XCTUnwrap(enfant(r, "dos"))
        XCTAssertEqual(d.genre, .dossier)
        XCTAssertEqual(d.etat, .complet)
        XCTAssertEqual(d.enfants.map(\.genre), [.fichier, .autres(nombre: 1)])
        XCTAssertEqual(d.enfants[1].id, d.id + "#autres")
        XCTAssertEqual(d.taille, d.enfants.reduce(0) { $0 + $1.taille })
        XCTAssertFalse(r.enfants.contains { if case .autres = $0.genre { return true }; return false })
    }

    func testLienSymboliqueNonSuiviNiCompte() throws {
        try ecrire("cible/gros", 80_000, dans: externe)
        try FileManager.default.createSymbolicLink(at: racine.appendingPathComponent("lien"),
                                                   withDestinationURL: externe.appendingPathComponent("cible"))
        try FileManager.default.createSymbolicLink(at: racine.appendingPathComponent("lienFichier"),
                                                   withDestinationURL: externe.appendingPathComponent("cible/gros"))
        let r = parcourir()
        XCTAssertEqual(r.taille, 0)
        XCTAssertTrue(r.enfants.isEmpty)
        XCTAssertEqual(r.etat, .complet)
    }

    func testSousDossierRefuseMarqueLesAncetres() throws {
        try XCTSkipIf(getuid() == 0, "root ignore les permissions")
        try ecrire("a/b/x", 50_000)
        let b = racine.appendingPathComponent("a/b")
        aRestaurer.append(b)
        XCTAssertEqual(chmod(b.path, 0o000), 0)
        let r = parcourir()
        let a = try XCTUnwrap(enfant(r, "a"))          // a pese 0 mais est garde : minimum
        let nb = try XCTUnwrap(enfant(a, "b"))         // b present malgre sa taille nulle
        XCTAssertEqual(nb.etat, .accesRefuse)
        XCTAssertEqual(nb.taille, 0)
        XCTAssertTrue(nb.minimum)
        XCTAssertTrue(a.minimum)
        XCTAssertTrue(r.minimum)
        XCTAssertEqual(r.etat, .complet)
    }

    func testNuageNonParcouru() throws {
        try ecrire("Library/CloudStorage/x", 50_000)
        try ecrire("Library/Mobile Documents/y", 50_000)
        try ecrire("Library/gros", 50_000)               // garde Library au-dessus du seuil
        let r = parcourir()
        let lib = try XCTUnwrap(enfant(r, "Library"))
        let c = try XCTUnwrap(enfant(lib, "CloudStorage"))
        XCTAssertEqual(c.genre, .nuage)
        XCTAssertEqual(c.taille, 0)
        XCTAssertEqual(c.etat, .complet)
        XCTAssertTrue(c.enfants.isEmpty)
        let m = try XCTUnwrap(enfant(lib, "Mobile Documents"))
        XCTAssertEqual(m.genre, .nuage)
        XCTAssertEqual(m.taille, 0)
        XCTAssertEqual(lib.taille, try XCTUnwrap(enfant(lib, "gros")).taille)
        XCTAssertFalse(r.minimum)
    }

    func testPaquetSansEnfants() throws {
        // `.utm` n'est pas declare paquet sur ce systeme : repli .app + Contents/Info.plist (note du plan).
        try ecrire("vm.app/Contents/Info.plist", 100)
        try ecrire("vm.app/Contents/disk.img", 50_000)
        let r = parcourir()
        let p = try XCTUnwrap(enfant(r, "vm.app"))
        XCTAssertEqual(p.genre, .paquet)
        XCTAssertTrue(p.enfants.isEmpty)
        XCTAssertGreaterThan(p.taille, 50_000)
        XCTAssertEqual(p.etat, .complet)
        XCTAssertFalse(p.estNavigable)
    }

    func testEvenementsDebutPuisUnParEnfant() throws {
        try ecrire("d1/f", 100); try ecrire("d2/f", 100); try ecrire("d3/f", 100)
        try ecrire("fichierRacine", 100)                 // un fichier n'est pas un enfant a parcourir
        let c = Collecteur()
        _ = parcourir(evenement: c.ajouter)
        let evts = c.evenements.filter { if case .dossierCourant = $0 { return false }; return true }
        XCTAssertEqual(evts.count, 4)
        guard case let .debut(enfants) = evts.first else { return XCTFail("debut attendu en premier") }
        XCTAssertEqual(enfants.map(\.nom).sorted(), ["d1", "d2", "d3"])
        XCTAssertTrue(enfants.allSatisfy { $0.etat == .enCours && $0.taille == 0 && $0.genre == .dossier })
        let t = termines(evts)
        XCTAssertEqual(t.map(\.1), [1, 2, 3])
        XCTAssertEqual(t.map(\.2), [3, 3, 3])
        XCTAssertEqual(Set(t.map(\.0.id)), Set(enfants.map(\.id)))
        XCTAssertTrue(t.allSatisfy { $0.0.etat == .complet && $0.0.taille > 0 })
    }

    func testAnnulationRendUnArbreIncomplet() throws {
        try ecrire("d1/f", 100); try ecrire("d2/f", 100); try ecrire("d3/f", 100)
        let jeton = JetonAnnulation()
        let c = Collecteur()
        let r = parcourir(jeton: jeton) { e in
            c.ajouter(e)
            if case .enfantTermine = e { jeton.annuler() }
        }
        XCTAssertEqual(r.etat, .incomplet)
        XCTAssertTrue(r.minimum)
        XCTAssertEqual(termines(c.evenements).count, 1)
        // Les deux dossiers non parcourus restent presents, incomplets.
        let incomplets = r.enfants.filter { $0.etat == .incomplet }
        XCTAssertEqual(incomplets.count, 2)
        XCTAssertTrue(incomplets.allSatisfy { $0.minimum && $0.taille == 0 })
    }

    // MARK: - Complements

    func testAnnulationEnProfondeurMarqueLesDossiersNonTermines() throws {
        try ecrire("d1/sous/f", 100); try ecrire("d1/z", 100)
        let jeton = JetonAnnulation()
        let c = Collecteur()
        let r = parcourir(jeton: jeton, horloge: HorlogeFactice(pas: .seconds(1))) { e in
            c.ajouter(e)
            if case .dossierCourant("d1/sous") = e { jeton.annuler() }
        }
        XCTAssertEqual(r.etat, .incomplet)
        XCTAssertTrue(termines(c.evenements).isEmpty)
        let d1 = try XCTUnwrap(enfant(r, "d1"))
        XCTAssertEqual(d1.etat, .incomplet)
        XCTAssertTrue(d1.minimum)
        let sous = try XCTUnwrap(enfant(d1, "sous"))
        XCTAssertEqual(sous.etat, .incomplet)
        XCTAssertEqual(sous.taille, 0)
    }

    func testJetonDejaAnnuleRendImmediatement() throws {
        try ecrire("d1/f", 100)
        let jeton = JetonAnnulation()
        jeton.annuler()
        XCTAssertTrue(jeton.estAnnule)
        let c = Collecteur()
        let r = parcourir(jeton: jeton, evenement: c.ajouter)
        XCTAssertEqual(r.etat, .incomplet)
        XCTAssertTrue(r.minimum)
        XCTAssertTrue(termines(c.evenements).isEmpty)
    }

    func testDossierCourantLimiteParLHorloge() throws {
        for i in 1...5 { try ecrire("d\(i)/s/f", 100) }
        // Horloge figee : un seul evenement sur tout le parcours.
        let figee = Collecteur()
        _ = parcourir(horloge: HorlogeFactice(pas: .zero), evenement: figee.ajouter)
        XCTAssertEqual(courants(figee.evenements).count, 1)
        // 249 ms entre lectures : sous l'intervalle de 250 ms, un evenement sur deux.
        let presque = Collecteur()
        _ = parcourir(horloge: HorlogeFactice(pas: .milliseconds(249)), evenement: presque.ajouter)
        XCTAssertEqual(courants(presque.evenements).count, 5)
        // 300 ms entre lectures : chaque dossier est signale, en chemin relatif.
        let libre = Collecteur()
        _ = parcourir(horloge: HorlogeFactice(pas: .milliseconds(300)), evenement: libre.ajouter)
        let cs = courants(libre.evenements)
        XCTAssertEqual(cs.count, 10)
        XCTAssertTrue(cs.contains("d1/s"))
        XCTAssertTrue(cs.allSatisfy { !$0.hasPrefix("/") })
    }

    func testDossierDisparuEnCoursEstIgnore() throws {
        try ecrire("d1/f", 100); try ecrire("d2/f", 50_000); try ecrire("d3/f", 100)
        let racine = self.racine!
        let c = Collecteur()
        let r = parcourir(horloge: HorlogeFactice(pas: .seconds(1))) { e in
            c.ajouter(e)
            if case .dossierCourant("d2") = e {
                try? FileManager.default.removeItem(at: racine.appendingPathComponent("d2"))
            }
        }
        XCTAssertEqual(r.etat, .complet)
        XCTAssertFalse(r.minimum)
        XCTAssertNil(enfant(r, "d2"))
        XCTAssertEqual(r.enfants.map(\.genre), [.autres(nombre: 2)])  // d1 et d3
        XCTAssertEqual(termines(c.evenements).map(\.1), [1, 2, 3])
    }

    // MARK: - Releve des node_modules

    private func nodeModules(_ evts: [EvenementParcours]) -> [DossierNodeModules] {
        evts.compactMap { if case let .nodeModules(d) = $0 { return d }; return nil }
    }

    private func idDe(_ relatif: String) -> String {
        CheminsEspaceDisque.normalise(racine) + "/" + relatif
    }

    func testNodeModulesDeProjetReleveMemePetit() throws {
        try ecrire("Desktop/p/node_modules/f", 100)
        let c = Collecteur()
        let r = parcourir { c.ajouter($0) }
        let releves = nodeModules(c.evenements)
        XCTAssertEqual(releves.count, 1)
        let d = try XCTUnwrap(releves.first)
        XCTAssertEqual(d.id, idDe("Desktop/p/node_modules"))
        XCTAssertEqual(d.url.lastPathComponent, "node_modules")
        XCTAssertGreaterThan(d.taille, 0)
        XCTAssertTrue(d.complet)
        // Mesure normale : la taille compte pour le parent (fondue sous le seuil).
        XCTAssertGreaterThanOrEqual(r.taille, d.taille)
    }

    func testNodeModulesImbriqueUneSeuleFois() throws {
        try ecrire("p/node_modules/a/node_modules/b/f", 20_000)
        try ecrire("p/node_modules/a/f", 100)
        let c = Collecteur()
        let r = parcourir { c.ajouter($0) }
        let releves = nodeModules(c.evenements)
        XCTAssertEqual(releves.map(\.id), [idDe("p/node_modules")])
        // Sa taille inclut l'imbrique, mesure normalement.
        XCTAssertGreaterThan(releves[0].taille, 20_000)
        let nm = try XCTUnwrap(enfant(enfant(r, "p"), "node_modules"))
        XCTAssertEqual(nm.taille, releves[0].taille)
    }

    func testNodeModulesDOutilIgnores() throws {
        try ecrire(".nvm/versions/node/v20/lib/node_modules/npm/f", 100)
        try ecrire(".vscode/extensions/x/node_modules/f", 100)
        try ecrire("Library/x/node_modules/f", 100)
        try ecrire("App.app/Contents/Info.plist", 100)
        try ecrire("App.app/Contents/node_modules/f", 100)
        try ecrire("Projets/Outil.bundle/Contents/Info.plist", 100)
        try ecrire("Projets/Outil.bundle/Contents/Resources/node_modules/f", 100)
        try ecrire("Projets/vrai/node_modules/f", 100)
        let c = Collecteur()
        _ = parcourir { c.ajouter($0) }
        // Les deux paquets sont bien vus comme tels (sinon le test ne prouverait rien).
        for chemin in ["App.app", "Projets/Outil.bundle"] {
            let v = try racine.appendingPathComponent(chemin).resourceValues(forKeys: [.isPackageKey])
            XCTAssertEqual(v.isPackage, true, chemin)
        }
        // Le seul releve est le temoin : rien sous un element cache, Library ou un paquet.
        XCTAssertEqual(nodeModules(c.evenements).map(\.id), [idDe("Projets/vrai/node_modules")])
    }

    func testNodeModulesRefuseNonReleve() throws {
        try ecrire("p/node_modules/f", 100)
        let nm = racine.appendingPathComponent("p/node_modules")
        aRestaurer.append(nm)
        XCTAssertEqual(chmod(nm.path, 0o000), 0)
        let c = Collecteur()
        let r = parcourir { c.ajouter($0) }
        XCTAssertEqual(enfant(enfant(r, "p"), "node_modules")?.etat, .accesRefuse)
        XCTAssertTrue(nodeModules(c.evenements).isEmpty)
    }

    func testNodeModulesInterrompu() throws {
        try ecrire("Desktop/p/node_modules/a/f", 100)
        try ecrire("Desktop/p/node_modules/b/f", 100)
        let jeton = JetonAnnulation()
        let c = Collecteur()
        // Annule a l'entree du second sous-dossier : le premier est deja mesure (ordre de listage libre).
        let r = parcourir(jeton: jeton, horloge: HorlogeFactice(pas: .seconds(1))) { e in
            c.ajouter(e)
            let entres = c.evenements.filter {
                if case let .dossierCourant(ch) = $0 { return ch.hasPrefix("Desktop/p/node_modules/") }
                return false
            }
            if entres.count == 2 { jeton.annuler() }
        }
        XCTAssertEqual(r.etat, .incomplet)
        let releves = nodeModules(c.evenements)
        XCTAssertEqual(releves.map(\.id), [idDe("Desktop/p/node_modules")])
        XCTAssertEqual(releves.first?.complet, false)
        XCTAssertGreaterThan(releves.first?.taille ?? 0, 0)
    }

    func testNodeModulesInterrompuAvantListageNonReleve() throws {
        try ecrire("Desktop/p/node_modules/a/f", 100)
        let jeton = JetonAnnulation()
        let c = Collecteur()
        let r = parcourir(jeton: jeton, horloge: HorlogeFactice(pas: .seconds(1))) { e in
            c.ajouter(e)
            if case .dossierCourant("Desktop/p/node_modules") = e { jeton.annuler() }
        }
        XCTAssertEqual(r.etat, .incomplet)
        XCTAssertTrue(nodeModules(c.evenements).isEmpty)
    }

    func testNodeModulesAvecDescendantRefuseEstPartiel() throws {
        try ecrire("p/node_modules/f", 100)
        try ecrire("p/node_modules/a/f", 100)
        let a = racine.appendingPathComponent("p/node_modules/a")
        aRestaurer.append(a)
        XCTAssertEqual(chmod(a.path, 0o000), 0)
        let c = Collecteur()
        _ = parcourir { c.ajouter($0) }
        let releves = nodeModules(c.evenements)
        XCTAssertEqual(releves.map(\.id), [idDe("p/node_modules")])
        XCTAssertEqual(releves.first?.complet, false)
    }

    func testNodeModulesDePremierNiveauReleve() throws {
        try ecrire("node_modules/f", 100)
        let c = Collecteur()
        _ = parcourir { c.ajouter($0) }
        let releves = nodeModules(c.evenements)
        XCTAssertEqual(releves.map(\.id), [idDe("node_modules")])
        XCTAssertEqual(releves.first?.complet, true)
    }
}
