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

    var recues: [URL] { verrou.lock(); defer { verrou.unlock() }; return _recues }
    var leve: Bool {
        get { verrou.lock(); defer { verrou.unlock() }; return _leve }
        set { verrou.lock(); defer { verrou.unlock() }; _leve = newValue }
    }

    func jeter(_ url: URL) throws {
        verrou.lock(); defer { verrou.unlock() }
        _recues.append(url)
        if _leve { throw Echec() }
    }
}

@MainActor
final class ExplorateurModeleTests: XCTestCase {
    private var racine: URL!
    private var externe: URL!
    private var corbeille: CorbeilleFactice!

    override func setUp() async throws {
        let tmp = FileManager.default.temporaryDirectory
        racine = tmp.appendingPathComponent("ExplorateurModeleTests-\(UUID().uuidString)")
        externe = tmp.appendingPathComponent("ExplorateurModeleTests-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
        corbeille = CorbeilleFactice()
    }

    override func tearDown() async throws {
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
}
