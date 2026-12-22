import XCTest
@testable import MonitorApp

final class MesureurOccupeTests: XCTestCase {

    private var racine: URL!

    override func setUpWithError() throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_mesure_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine,
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Certains tests rendent la racine illisible : sans restauration des
        // droits, le menage echouerait et laisserait un dossier derriere lui.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: racine.path)
        try? FileManager.default.removeItem(at: racine)
    }

    @discardableResult
    private func ecrire(_ chemin: String, octets: Int) throws -> Int64 {
        let url = racine.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0, count: octets).write(to: url)
        // L'espace alloue depend du systeme de fichiers : on le redemande
        // plutot que de supposer une correspondance exacte.
        let valeurs = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(valeurs.totalFileAllocatedSize ?? octets)
    }

    private func rendreRacineIllisible() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: racine.path)
    }

    func testMesureAnnuleeNeRendJamaisUnTotalPartiel() async throws {
        try ecrire("a", octets: 10_000)
        let racine = self.racine!
        let tache = Task.detached { () -> MesureOccupe in
            // Annulee avant la mesure : la boucle s'arrete des le premier element.
            withUnsafeCurrentTask { $0?.cancel() }
            return MesureurOccupe().mesurer(racines: [racine], exclusions: [])
        }
        let r = await tache.value
        XCTAssertEqual(r, .illisible)
    }

    func testMesureSommeLesFichiers() throws {
        let a = try ecrire("appA/fichier.bin", octets: 1000)
        let b = try ecrire("appB/sous/fichier.bin", octets: 2000)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []),
                       .octets(a + b))
        // La mesure ne supprime rien.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("appA/fichier.bin").path))
    }

    func testRacineVideRendZeroOctet() {
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []),
                       .octets(0))
    }

    func testRacineAbsenteRendAbsent() {
        let absente = racine.appendingPathComponent("nexistepas")
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [absente], exclusions: []),
                       .absent)
    }

    func testLesFichiersCachesSontComptes() throws {
        try ecrire("appA/.cache-interne/fichier.bin", octets: 4096)
        try ecrire("appB/visible.bin", octets: 1024)
        guard case .octets(let n) = MesureurOccupe().mesurer(racines: [racine], exclusions: [])
        else { return XCTFail("mesure attendue") }
        XCTAssertGreaterThan(n, 1024, "le fichier cache doit etre compte")
    }

    // Une racine illisible n'est pas un dossier vide : « je n'ai pas pu
    // regarder » ne doit jamais s'afficher 0.
    func testRacineIllisibleRendAccesRefuse() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try rendreRacineIllisible()
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []),
                       .accesRefuse)
    }

    // Un echec local plus bas dans l'arbre est saute : mesure partielle.
    func testUnSousRepertoireIllisibleNAnnulePasLaMesure() throws {
        let taille = try ecrire("visible.bin", octets: 1000)
        try ecrire("appA/cache.bin", octets: 2000)
        let sous = racine.appendingPathComponent("appA")
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: sous.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                   ofItemAtPath: sous.path)
        }
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []),
                       .octets(taille))
    }

    func testExclusionIgnoreeALaMesure() throws {
        try ecrire("Homebrew/a.tar.gz", octets: 50_000)
        let parti = try ecrire("autre/b.bin", octets: 20_000)
        let exclu = racine.appendingPathComponent("Homebrew/")   // barre finale volontaire
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: [exclu]),
                       .octets(parti))
    }

    func testLienSymboliqueNonSuivi() throws {
        let dehors = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_dehors_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dehors) }
        try Data(repeating: 1, count: 80_000).write(to: dehors.appendingPathComponent("precieux"))
        try FileManager.default.createSymbolicLink(at: racine.appendingPathComponent("lien"),
                                                   withDestinationURL: dehors)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []), .octets(0))
    }

    func testPlusieursRacinesDontUneAbsente() throws {
        let n = try ecrire("x", octets: 10_000)
        let absente = racine.appendingPathComponent("nexiste-pas")
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine, absente], exclusions: []),
                       .octets(n))
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [absente], exclusions: []), .absent)
    }

    // Un echec global sur une racine l'emporte sur le total des autres.
    func testEchecSurUneRacineLEmporteSurLeTotal() throws {
        try ecrire("a.bin", octets: 1000)
        let autre = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_mesure_bis_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: autre, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 1000).write(to: autre.appendingPathComponent("b.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: autre.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: autre.path)
            try? FileManager.default.removeItem(at: autre)
        }
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine, autre], exclusions: []),
                       .accesRefuse)
    }

    func testRacineEgaleOuDansUneExclusionNeCompteRien() throws {
        try ecrire("Homebrew/f.bin", octets: 5000)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: [racine]), .octets(0))
        let sous = racine.appendingPathComponent("Homebrew")
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [sous], exclusions: [racine]), .octets(0))
    }

    func testRacineAbsenteExclueResteAbsente() {
        let absente = racine.appendingPathComponent("nexistepas")
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [absente], exclusions: [racine]), .absent)
    }

    func testRacineLienSymboliqueEstIllisible() throws {
        let dehors = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_dehors_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dehors) }
        try Data(repeating: 1, count: 80_000).write(to: dehors.appendingPathComponent("precieux"))
        let lien = racine.appendingPathComponent("lienRacine")
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: dehors)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [lien], exclusions: []), .illisible)
    }
}
