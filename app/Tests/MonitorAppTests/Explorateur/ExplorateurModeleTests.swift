import XCTest
@testable import MonitorApp

/// Corbeille de test : enregistre les URL recues, ne touche jamais au disque, peut lever.
final class CorbeilleFactice: Corbeille, @unchecked Sendable {
    struct Echec: LocalizedError {
        var errorDescription: String? { "fichier verrouillé" }
    }

    private let verrou = NSLock()
    private var _recues: [URL] = []
    private var _leve = false
    private var _echouePour: Set<String> = []
    private var _bloque = false
    private let porte = NSCondition()

    var recues: [URL] { verrou.lock(); defer { verrou.unlock() }; return _recues }
    var leve: Bool {
        get { verrou.lock(); defer { verrou.unlock() }; return _leve }
        set { verrou.lock(); defer { verrou.unlock() }; _leve = newValue }
    }

    /// Chemins (standardises) sur lesquels `jeter` leve.
    var echouePour: Set<String> {
        get { verrou.lock(); defer { verrou.unlock() }; return _echouePour }
        set { verrou.lock(); defer { verrou.unlock() }; _echouePour = newValue }
    }

    /// Les prochains `jeter` attendent `liberer()` (au plus 5 s, jamais de fil bloque a vie).
    func bloquer() { porte.lock(); _bloque = true; porte.unlock() }
    func liberer() { porte.lock(); _bloque = false; porte.broadcast(); porte.unlock() }

    func jeter(_ url: URL) throws {
        verrou.lock()
        _recues.append(url)
        let echoue = _leve || _echouePour.contains(url.standardizedFileURL.path)
        verrou.unlock()
        let echeance = Date().addingTimeInterval(5)
        porte.lock()
        while _bloque && porte.wait(until: echeance) {}
        porte.unlock()
        if echoue { throw Echec() }
    }
}

@MainActor
final class ExplorateurModeleTests: XCTestCase {
    private var racine: URL!
    private var externe: URL!
    private var corbeille: CorbeilleFactice!
    /// Dossiers rendus illisibles par un test, rouverts au tearDown.
    private var verrouilles: [URL] = []

    override func setUp() async throws {
        let tmp = FileManager.default.temporaryDirectory
        racine = tmp.appendingPathComponent("ExplorateurModeleTests-\(UUID().uuidString)")
        externe = tmp.appendingPathComponent("ExplorateurModeleTests-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        corbeille = CorbeilleFactice()
    }

    override func tearDown() async throws {
        for u in verrouilles {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        }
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

    private func modele(file: DispatchQueue? = nil) -> ExplorateurModele {
        ExplorateurModele(parcoureur: Parcoureur(racine: racine, seuil: 10_000),
                          corbeille: corbeille, racinesCatalogue: [], file: file)
    }

    private func id(_ relatif: String) -> String {
        CheminsEspaceDisque.normalise(racine) + "/" + relatif
    }

    private func analyserJusquaLaFin(_ m: ExplorateurModele) async {
        m.analyser()
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")
    }

    // MARK: - Scenarios

    func testAnalyseCompletePuisNavigation() async throws {
        try ecrire("Projets/a.bin", 50_000); try ecrire("Projets/b.bin", 30_000)
        try ecrire("gros.bin", 20_000)
        let m = modele()
        XCTAssertEqual(m.phase, .accueil)
        await analyserJusquaLaFin(m)

        let r = try XCTUnwrap(m.racine)
        XCTAssertEqual(r.etat, .complet)
        XCTAssertEqual(Set(r.enfants.map(\.id)), [id("Projets"), id("gros.bin")])
        XCTAssertEqual(m.courant?.id, r.id)

        m.ouvrir(id("gros.bin"))                       // fichier : pas navigable
        XCTAssertEqual(m.chemin, [])
        m.ouvrir(id("Projets/a.bin"))                  // pas un enfant direct
        XCTAssertEqual(m.chemin, [])

        m.ouvrir(id("Projets"))
        XCTAssertEqual(m.chemin, [id("Projets")])
        XCTAssertEqual(m.courant?.id, id("Projets"))
        XCTAssertEqual(m.courant?.enfants.map(\.nom), ["a.bin", "b.bin"])

        m.remonter(a: -1)
        XCTAssertEqual(m.chemin, [])
        XCTAssertEqual(m.courant?.id, r.id)
    }

    func testJeterRetireEtAnnonceLaCorbeille() async throws {
        try ecrire("Projets/a.bin", 50_000); try ecrire("Projets/b.bin", 30_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        m.ouvrir(id("Projets"))
        let avant = try XCTUnwrap(m.racine?.taille)
        let fichier = try XCTUnwrap(m.courant?.enfants.first { $0.nom == "b.bin" })
        XCTAssertEqual(m.action(pour: fichier), .corbeille)

        await m.jeter(fichier.id)

        XCTAssertEqual(corbeille.recues, [fichier.url])
        XCTAssertEqual(m.racine?.taille, avant - fichier.taille)
        XCTAssertNil(m.racine?.descendant(chemin: [id("Projets"), fichier.id]))
        XCTAssertEqual(m.chemin, [id("Projets")])
        let message = try XCTUnwrap(m.messages[id("Projets")])
        XCTAssertTrue(message.contains("« b.bin »"), message)
        XCTAssertTrue(message.contains("quand vous la viderez"), message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fichier.url.path))   // jamais de vrai disque
    }

    func testJeterLeDernierEnfantTronqueLeChemin() async throws {
        try ecrire("Projets/a.bin", 50_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        m.ouvrir(id("Projets"))
        XCTAssertEqual(m.chemin, [id("Projets")])

        await m.jeter(id("Projets/a.bin"))

        XCTAssertEqual(corbeille.recues.count, 1)
        XCTAssertEqual(m.chemin, [])                 // Projets vide : plus navigable
        XCTAssertEqual(m.courant?.id, m.racine?.id)
    }

    func testEchecCorbeilleNeChangeRien() async throws {
        try ecrire("Projets/a.bin", 50_000); try ecrire("Projets/b.bin", 30_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        corbeille.leve = true
        let avant = try XCTUnwrap(m.racine)

        await m.jeter(id("Projets/b.bin"))

        XCTAssertEqual(corbeille.recues.count, 1)
        XCTAssertEqual(m.racine, avant)
        let message = try XCTUnwrap(m.messages[id("Projets/b.bin")])
        XCTAssertTrue(message.hasPrefix("Impossible de mettre à la Corbeille"), message)
        XCTAssertTrue(message.contains("fichier verrouillé"), message)
    }

    func testPasDeCorbeillePendantLeParcours() async throws {
        try ecrire("Projets/a.bin", 50_000)
        let file = DispatchQueue(label: "test.explorateur", qos: .utility)
        file.suspend()
        var suspendue = true
        defer { if suspendue { file.resume() } }
        let m = modele(file: file)

        m.analyser()
        guard case .enCours = m.phase else { return XCTFail("phase : \(m.phase)") }
        let url = racine.appendingPathComponent("Projets/a.bin")
        let fichier = Noeud(id: id("Projets/a.bin"), url: url, nom: "a.bin", genre: .fichier,
                            taille: 50_000, etat: .complet, minimum: false, enfants: [])
        XCTAssertEqual(m.action(pour: fichier), .afficherSeulement(.parcoursEnCours))
        await m.jeter(fichier.id)
        XCTAssertTrue(corbeille.recues.isEmpty)

        file.resume(); suspendue = false
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")
        XCTAssertEqual(m.action(pour: fichier), .corbeille)
    }

    func testRelanceNIgnorePasLaGeneration() async throws {
        for i in 0..<20 { try ecrire("d\(i)/f.bin", 20_000) }
        let m = modele()
        m.analyser()
        m.analyser()
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")

        let r = try XCTUnwrap(m.racine)
        XCTAssertEqual(r.etat, .complet)
        XCTAssertEqual(r.enfants.count, 20)
        XCTAssertEqual(Set(r.enfants.map(\.id)), Set((0..<20).map { id("d\($0)") }))
        XCTAssertEqual(r.taille, r.enfants.reduce(0) { $0 + $1.taille })
    }

    func testJeterRefuseHorsRacine() async throws {
        try ecrire("Projets/a.bin", 50_000)
        try ecrire("ailleurs/x.bin", 50_000, dans: externe)
        let m = modele()
        await analyserJusquaLaFin(m)
        let projets = try XCTUnwrap(m.racine?.enfants.first { $0.id == id("Projets") })

        // Depuis le clic, Projets est devenu un lien vers l'exterieur de la racine.
        try FileManager.default.removeItem(at: projets.url)
        try FileManager.default.createSymbolicLink(at: projets.url,
                                                   withDestinationURL: externe.appendingPathComponent("ailleurs"))

        await m.jeter(id("Projets/a.bin"))
        await m.jeter(id("Projets"))

        XCTAssertTrue(corbeille.recues.isEmpty)
        XCTAssertEqual(m.racine?.enfants.first { $0.id == id("Projets") }, projets)
    }

    func testJeterRefuseUnElementProtege() async throws {
        try ecrire("Library/a.bin", 50_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        await m.jeter(id("Library"))
        await m.jeter(CheminsEspaceDisque.normalise(racine))
        XCTAssertTrue(corbeille.recues.isEmpty)
    }

    func testArreterGardeLArbrePartiel() async throws {
        try ecrire("Projets/a.bin", 50_000)
        let file = DispatchQueue(label: "test.explorateur.arret", qos: .utility)
        file.suspend()
        let m = modele(file: file)
        m.analyser()
        m.arreter()
        file.resume()
        let arrete = await sonderAsync(delai: 5) { m.phase == .arrete }
        XCTAssertTrue(arrete, "phase : \(m.phase)")
        XCTAssertEqual(m.racine?.etat, .incomplet)
        XCTAssertEqual(m.racine?.minimum, true)
    }
    // MARK: - node_modules

    private func entree(_ m: ExplorateurModele, _ relatif: String) throws -> DossierNodeModules {
        try XCTUnwrap(m.nodeModules.first { $0.id == id(relatif) }, "\(relatif) non releve")
    }

    func testJeterDansUnNodeModulesReduitSonEntreeEtResteTrie() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p1/node_modules/b.bin", 60_000)
        try ecrire("p2/node_modules/a.bin", 80_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        let p1 = try entree(m, "p1/node_modules")
        let p2 = try entree(m, "p2/node_modules")
        XCTAssertEqual(m.nodeModules.map(\.id), [p1.id, p2.id])
        m.ouvrir(id("p1")); m.ouvrir(id("p1/node_modules"))
        let fichier = try XCTUnwrap(m.courant?.enfants.first { $0.nom == "b.bin" })
        let total = m.totalNodeModulesJetables

        await m.jeter(fichier.id)

        XCTAssertEqual(corbeille.recues, [fichier.url])
        XCTAssertEqual(try entree(m, "p1/node_modules").taille, p1.taille - fichier.taille)
        XCTAssertEqual(m.nodeModules.map(\.id), [p2.id, p1.id])
        XCTAssertEqual(m.totalNodeModulesJetables, total - fichier.taille)
    }

    func testNodeModulesRelevesTriesEtReinitialises() async throws {
        try ecrire("p1/node_modules/a.bin", 20_000)
        try ecrire("p2/node_modules/a.bin", 60_000)
        try ecrire("p3/node_modules/a.bin", 40_000)
        let m = modele()
        XCTAssertEqual(m.nodeModules, [])
        // Deux analyses d'affilee : la premiere, perimee, ne doit rien ajouter.
        m.analyser()
        await analyserJusquaLaFin(m)
        XCTAssertEqual(m.nodeModules.map(\.id),
                       [id("p2/node_modules"), id("p3/node_modules"), id("p1/node_modules")])
        XCTAssertTrue(m.nodeModules.allSatisfy(\.complet))
        XCTAssertEqual(m.totalNodeModulesJetables, m.nodeModules.reduce(0) { $0 + $1.taille })

        // Une nouvelle analyse repart d'une liste vide, sans doublon a la fin.
        await analyserJusquaLaFin(m)
        XCTAssertEqual(m.nodeModules.map(\.id),
                       [id("p2/node_modules"), id("p3/node_modules"), id("p1/node_modules")])
    }

    func testJeterNodeModulesRetireDeLArbreEtDeLaListe() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p1/src.bin", 30_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        let nm = try entree(m, "p1/node_modules")
        let avant = try XCTUnwrap(m.racine?.taille)
        XCTAssertNotNil(m.racine?.descendant(chemin: [id("p1"), id("p1/node_modules")]))

        let ok = await m.jeterNodeModules(nm.id)

        XCTAssertTrue(ok)
        XCTAssertEqual(corbeille.recues, [nm.url])
        XCTAssertEqual(m.racine?.taille, avant - nm.taille)
        XCTAssertNil(m.racine?.descendant(chemin: [id("p1"), id("p1/node_modules")]))
        XCTAssertEqual(m.nodeModules, [])
        let message = try XCTUnwrap(m.messageNodeModules)
        XCTAssertTrue(message.contains("quand vous la viderez"), message)
        XCTAssertFalse(message.contains("libéré.") || message.contains("libérés"), message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: nm.url.path))   // jamais de vrai disque
    }

    func testToutJeterContinueApresUnEchec() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p2/node_modules/a.bin", 40_000)
        try ecrire("p3/node_modules/a.bin", 20_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        let (n1, n2, n3) = (try entree(m, "p1/node_modules"), try entree(m, "p2/node_modules"),
                            try entree(m, "p3/node_modules"))
        XCTAssertEqual(m.nodeModules.map(\.id), [n1.id, n2.id, n3.id])
        corbeille.echouePour = [n2.url.standardizedFileURL.path]
        let avant = try XCTUnwrap(m.racine?.taille)

        let bilan = await m.jeterTousNodeModules()

        XCTAssertEqual(bilan, ExplorateurModele.BilanCorbeille(deplaces: 2, echecs: 1))
        XCTAssertEqual(corbeille.recues, [n1.url, n2.url, n3.url])     // un par un, dans l'ordre
        XCTAssertEqual(m.racine?.taille, avant - n1.taille - n3.taille)
        XCTAssertNotNil(m.racine?.descendant(chemin: [id("p2"), id("p2/node_modules")]))
        XCTAssertEqual(m.nodeModules, [n2])
        XCTAssertEqual(m.messageNodeModules,
                       "2 dossiers déplacés dans la Corbeille, 1 échec — l'espace sera libéré quand vous la viderez.")

        corbeille.echouePour = []
        let fin = await m.jeterTousNodeModules()
        XCTAssertEqual(fin, ExplorateurModele.BilanCorbeille(deplaces: 1, echecs: 0))
        XCTAssertEqual(m.messageNodeModules,
                       "1 dossier déplacé dans la Corbeille — l'espace sera libéré quand vous la viderez.")
        XCTAssertEqual(m.nodeModules, [])
    }

    func testIncompletExcluDeTout() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p2/node_modules/ok.bin", 40_000)
        try ecrire("p2/node_modules/ferme/x.bin", 1_000)
        let ferme = racine.appendingPathComponent("p2/node_modules/ferme")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: ferme.path)
        verrouilles.append(ferme)
        let m = modele()
        await analyserJusquaLaFin(m)
        let complet = try entree(m, "p1/node_modules")
        let partiel = try entree(m, "p2/node_modules")
        XCTAssertTrue(complet.complet)
        XCTAssertFalse(partiel.complet)
        XCTAssertEqual(m.totalNodeModulesJetables, complet.taille)

        let bilan = await m.jeterTousNodeModules()

        XCTAssertEqual(bilan, ExplorateurModele.BilanCorbeille(deplaces: 1, echecs: 0))
        XCTAssertEqual(corbeille.recues, [complet.url])
        XCTAssertEqual(m.nodeModules, [partiel])
        XCTAssertEqual(m.totalNodeModulesJetables, 0)

        // Jetable un par un.
        let ok = await m.jeterNodeModules(partiel.id)
        XCTAssertTrue(ok)
        XCTAssertEqual(corbeille.recues, [complet.url, partiel.url])
        XCTAssertEqual(m.nodeModules, [])
    }

    func testPetitNodeModulesFonduSoustrait() async throws {
        // seuil 10 000 : node_modules de p (3 000) fondu dans « Autres » de p avec petit.bin.
        try ecrire("p/gros.bin", 50_000)
        try ecrire("p/petit.bin", 1_000)
        try ecrire("p/node_modules/x.bin", 3_000)
        // q/proj (fondu entier dans « Autres » de q) contient un node_modules.
        try ecrire("q/gros.bin", 50_000)
        try ecrire("q/proj/package.json", 500)
        try ecrire("q/proj/node_modules/y.bin", 2_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        let r0 = try XCTUnwrap(m.racine)
        let p0 = try XCTUnwrap(r0.descendant(chemin: [id("p")]))
        let autresP0 = try XCTUnwrap(p0.enfants.first { $0.id == id("p") + "#autres" })
        XCTAssertEqual(autresP0.genre, .autres(nombre: 2))
        XCTAssertNil(p0.enfants.first { $0.id == id("p/node_modules") })
        let nmP = try entree(m, "p/node_modules")
        let nmQ = try entree(m, "q/proj/node_modules")

        let okP = await m.jeterNodeModules(nmP.id)
        XCTAssertTrue(okP)
        let r1 = try XCTUnwrap(m.racine)
        let p1 = try XCTUnwrap(r1.descendant(chemin: [id("p")]))
        let autresP1 = try XCTUnwrap(p1.enfants.first { $0.id == id("p") + "#autres" })
        XCTAssertEqual(autresP1.genre, .autres(nombre: 1))
        XCTAssertEqual(autresP1.taille, autresP0.taille - nmP.taille)
        XCTAssertEqual(p1.taille, p0.taille - nmP.taille)
        XCTAssertEqual(r1.taille, r0.taille - nmP.taille)

        let q0 = try XCTUnwrap(r1.descendant(chemin: [id("q")]))
        let autresQ0 = try XCTUnwrap(q0.enfants.first { $0.id == id("q") + "#autres" })
        XCTAssertEqual(autresQ0.genre, .autres(nombre: 1))
        let okQ = await m.jeterNodeModules(nmQ.id)
        XCTAssertTrue(okQ)
        let r2 = try XCTUnwrap(m.racine)
        let q1 = try XCTUnwrap(r2.descendant(chemin: [id("q")]))
        let autresQ1 = try XCTUnwrap(q1.enfants.first { $0.id == id("q") + "#autres" })
        XCTAssertEqual(autresQ1.genre, .autres(nombre: 1))   // proj reste, plus petit
        XCTAssertEqual(autresQ1.taille, autresQ0.taille - nmQ.taille)
        XCTAssertEqual(q1.taille, q0.taille - nmQ.taille)
        XCTAssertEqual(r2.taille, r1.taille - nmQ.taille)
        XCTAssertEqual(m.nodeModules, [])
    }

    func testNodeModulesRefuseHorsRacineOuLien() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p2/node_modules/a.bin", 50_000)
        try ecrire("p3/node_modules/a.bin", 40_000)
        try ecrire("interne/a.bin", 1_000)
        try ecrire("ailleurs/node_modules/a.bin", 1_000, dans: externe)
        let m = modele()
        await analyserJusquaLaFin(m)
        let avant = m.nodeModules
        let arbre = m.racine
        XCTAssertEqual(avant.count, 3)

        // Depuis l'analyse : p1 devient un lien hors de la racine,
        let p1 = racine.appendingPathComponent("p1")
        try FileManager.default.removeItem(at: p1)
        try FileManager.default.createSymbolicLink(at: p1, withDestinationURL: externe.appendingPathComponent("ailleurs"))
        // p2/node_modules un lien vers un dossier de la racine,
        let nm2 = racine.appendingPathComponent("p2/node_modules")
        try FileManager.default.removeItem(at: nm2)
        try FileManager.default.createSymbolicLink(at: nm2, withDestinationURL: racine.appendingPathComponent("interne"))
        // p3 un lien vers un dossier de la racine (lien sur un ancetre).
        let p3 = racine.appendingPathComponent("p3")
        let p3bis = racine.appendingPathComponent("p3bis")
        try FileManager.default.moveItem(at: p3, to: p3bis)
        try FileManager.default.createSymbolicLink(at: p3, withDestinationURL: p3bis)

        for e in avant {
            let ok = await m.jeterNodeModules(e.id)
            XCTAssertFalse(ok, e.id)
        }
        let inconnu = await m.jeterNodeModules(id("inconnu/node_modules"))
        XCTAssertFalse(inconnu)
        let bilan = await m.jeterTousNodeModules()

        XCTAssertEqual(bilan, ExplorateurModele.BilanCorbeille(deplaces: 0, echecs: 3))
        XCTAssertEqual(m.messageNodeModules, "Aucun dossier déplacé, 3 échecs.")
        XCTAssertTrue(corbeille.recues.isEmpty)
        XCTAssertEqual(m.nodeModules, avant)
        XCTAssertEqual(m.racine, arbre)
    }

    func testNodeModulesRefusePendantLeParcours() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        let file = DispatchQueue(label: "test.explorateur.nm.encours", qos: .utility)
        let m = modele(file: file)
        await analyserJusquaLaFin(m)
        let nm = try entree(m, "p1/node_modules")

        file.suspend()
        var suspendue = true
        defer { if suspendue { file.resume() } }
        m.analyser()
        guard case .enCours = m.phase else { return XCTFail("phase : \(m.phase)") }
        XCTAssertEqual(m.nodeModules, [])
        let ok = await m.jeterNodeModules(nm.id)
        let bilan = await m.jeterTousNodeModules()
        XCTAssertFalse(ok)
        XCTAssertEqual(bilan, ExplorateurModele.BilanCorbeille(deplaces: 0, echecs: 0))
        XCTAssertTrue(corbeille.recues.isEmpty)

        file.resume(); suspendue = false
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")
        XCTAssertEqual(m.nodeModules.map(\.id), [nm.id])
    }

    func testReconnaissanceDuModele() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        let m = modele()
        await analyserJusquaLaFin(m)
        let nm = try XCTUnwrap(m.racine?.descendant(chemin: [id("p1"), id("p1/node_modules")]))
        XCTAssertEqual(m.reconnaissance(pour: nm)?.etiquette, "Dépendances npm")
        let p1 = try XCTUnwrap(m.racine?.descendant(chemin: [id("p1")]))
        XCTAssertNil(m.reconnaissance(pour: p1))
    }
    func testMessageDuBilan() {
        typealias B = ExplorateurModele.BilanCorbeille
        let suite = " — l'espace sera libéré quand vous la viderez."
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 1, echecs: 0)), "1 dossier déplacé dans la Corbeille" + suite)
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 3, echecs: 0)), "3 dossiers déplacés dans la Corbeille" + suite)
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 3, echecs: 1)),
                       "3 dossiers déplacés dans la Corbeille, 1 échec" + suite)
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 1, echecs: 2)),
                       "1 dossier déplacé dans la Corbeille, 2 échecs" + suite)
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 0, echecs: 1)), "Aucun dossier déplacé, 1 échec.")
        XCTAssertEqual(ExplorateurModele.message(B(deplaces: 0, echecs: 2)), "Aucun dossier déplacé, 2 échecs.")
    }

    func testToutJeterSArreteSiUneAnalyseRepart() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p2/node_modules/a.bin", 40_000)
        try ecrire("p3/node_modules/a.bin", 20_000)
        let file = DispatchQueue(label: "test.explorateur.nm.tout", qos: .utility)
        let m = modele(file: file)
        await analyserJusquaLaFin(m)
        let n1 = try entree(m, "p1/node_modules")

        // Le premier envoi reste dans la Corbeille le temps de relancer l'analyse.
        corbeille.bloquer()
        var bloquee = true
        defer { if bloquee { corbeille.liberer() } }
        let lot = Task { await m.jeterTousNodeModules() }
        let premier = await sonderAsync(delai: 5) { self.corbeille.recues.count == 1 }
        XCTAssertTrue(premier)

        // Nouvelle analyse, suspendue puis menee a son terme : ses entrees (completes) n'ont
        // pas ete confirmees par l'utilisateur.
        file.suspend()
        m.analyser()
        XCTAssertEqual(m.nodeModules, [])
        file.resume()
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")
        XCTAssertEqual(m.nodeModules.count, 3)
        let apres = m.nodeModules
        let arbre = m.racine

        corbeille.liberer(); bloquee = false
        let bilan = await lot.value

        XCTAssertEqual(bilan, ExplorateurModele.BilanCorbeille(deplaces: 1, echecs: 0))
        XCTAssertEqual(corbeille.recues, [n1.url])          // rien de la nouvelle analyse
        XCTAssertNil(m.messageNodeModules)
        XCTAssertEqual(m.nodeModules, apres)
        XCTAssertEqual(m.racine, arbre)
    }

    func testJeterNodeModulesSansMessageSiUneAnalyseRepart() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        let file = DispatchQueue(label: "test.explorateur.nm.un", qos: .utility)
        let m = modele(file: file)
        await analyserJusquaLaFin(m)
        let n1 = try entree(m, "p1/node_modules")

        corbeille.bloquer()
        var bloquee = true
        defer { if bloquee { corbeille.liberer() } }
        let envoi = Task { await m.jeterNodeModules(n1.id) }
        let recu = await sonderAsync(delai: 5) { self.corbeille.recues.count == 1 }
        XCTAssertTrue(recu)
        file.suspend()
        var suspendue = true
        defer { if suspendue { file.resume() } }
        m.analyser()
        corbeille.liberer(); bloquee = false
        _ = await envoi.value
        XCTAssertNil(m.messageNodeModules)
        file.resume(); suspendue = false
        let fini = await sonderAsync(delai: 5) { m.phase == .termine }
        XCTAssertTrue(fini, "phase : \(m.phase)")
    }

    func testJeterUnProjetRetireSesNodeModules() async throws {
        try ecrire("p1/node_modules/a.bin", 60_000)
        try ecrire("p1/src.bin", 30_000)
        try ecrire("p10/node_modules/a.bin", 40_000)     // meme prefixe de caracteres, autre projet
        let m = modele()
        await analyserJusquaLaFin(m)
        let n10 = try entree(m, "p10/node_modules")
        XCTAssertEqual(m.nodeModules.count, 2)
        let avant = try XCTUnwrap(m.racine?.taille)
        let p1 = try XCTUnwrap(m.racine?.enfants.first { $0.id == id("p1") })

        await m.jeter(id("p1"))

        XCTAssertEqual(corbeille.recues, [p1.url])
        XCTAssertEqual(m.nodeModules, [n10])
        XCTAssertEqual(m.totalNodeModulesJetables, n10.taille)
        XCTAssertEqual(m.racine?.taille, avant - p1.taille)
        // Rien ne reste a soustraire : l'entree n'est plus jetable.
        let ok = await m.jeterNodeModules(id("p1/node_modules"))
        XCTAssertFalse(ok)
        XCTAssertEqual(m.racine?.taille, avant - p1.taille)
    }
}
