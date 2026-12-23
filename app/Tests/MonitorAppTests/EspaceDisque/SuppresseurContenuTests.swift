import XCTest
@testable import MonitorApp

final class SuppresseurContenuTests: XCTestCase {

    private var racine: URL!

    override func setUpWithError() throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_suppr_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine,
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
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
        let valeurs = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(valeurs.totalFileAllocatedSize ?? octets)
    }

    private func rendreRacineIllisible() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: racine.path)
    }

    func testRacineAbsenteNEstPasUneErreur() throws {
        let absente = racine.appendingPathComponent("nexistepas")
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [absente], exclusions: []), 0)
    }

    func testViderSupprimeEtRendCeQuiAEteLibere() throws {
        let taille = try ecrire("appA/fichier.bin", octets: 1500)
        let libere = try SuppresseurContenu().vider(racines: [racine], exclusions: [])
        XCTAssertEqual(libere, taille)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []), .octets(0))
        // La racine elle-meme survit.
        XCTAssertTrue(FileManager.default.fileExists(atPath: racine.path))
    }

    // Vider est opportuniste : un element impossible a supprimer ne fait pas
    // echouer le reste.
    func testUnEchecPartielNArretePasLeReste() throws {
        try ecrire("appA/fichier.bin", octets: 500)
        let tailleB = try ecrire("appB/fichier.bin", octets: 700)
        let protege = racine.appendingPathComponent("appA")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: protege.path)
        defer { try? FileManager.default.setAttributes([.immutable: false],
                                                       ofItemAtPath: protege.path) }
        let libere = try SuppresseurContenu().vider(racines: [racine], exclusions: [])
        XCTAssertEqual(libere, tailleB)
    }

    func testLesFichiersCachesSontSupprimesEtComptes() throws {
        try ecrire("appA/.cache-interne/fichier.bin", octets: 4096)
        try ecrire("appB/visible.bin", octets: 1024)
        guard case .octets(let avant) = MesureurOccupe().mesurer(racines: [racine], exclusions: [])
        else { return XCTFail("mesure attendue") }
        XCTAssertGreaterThan(avant, 1024)
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [racine], exclusions: []), avant)
        XCTAssertEqual(MesureurOccupe().mesurer(racines: [racine], exclusions: []), .octets(0))
    }

    // Ruling 32 : un vidage qui n'a rien pu lister doit lever, pas rendre 0.
    func testUneRacineIllisibleFaitEchouerLeVidage() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try rendreRacineIllisible()
        XCTAssertThrowsError(try SuppresseurContenu().vider(racines: [racine], exclusions: [])) { _ in }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: racine.path)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("appA/fichier.bin").path))
    }

    func testExclusionIgnoreeALaSuppression() throws {
        let garde = try ecrire("Homebrew/a.tar.gz", octets: 50_000)
        let parti = try ecrire("autre/b.bin", octets: 20_000)
        let exclu = racine.appendingPathComponent("Homebrew/")   // barre finale volontaire
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [racine], exclusions: [exclu]), parti)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("Homebrew/a.tar.gz").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("autre").path))
        _ = garde
    }

    // Exclusion a l'interieur d'un element de premier niveau : on descend au
    // lieu de supprimer le parent en bloc.
    func testExclusionProfondePreserveSonParent() throws {
        try ecrire("app/garde/a.bin", octets: 30_000)
        let parti = try ecrire("app/jette.bin", octets: 20_000)
        let exclu = racine.appendingPathComponent("app/garde")
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [racine], exclusions: [exclu]), parti)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("app/garde/a.bin").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("app/jette.bin").path))
    }

    func testLienSymboliqueNonSuivi() throws {
        let dehors = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_dehors_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dehors) }
        try Data(repeating: 1, count: 80_000).write(to: dehors.appendingPathComponent("precieux"))
        try FileManager.default.createSymbolicLink(at: racine.appendingPathComponent("lien"),
                                                   withDestinationURL: dehors)
        try SuppresseurContenu().vider(racines: [racine], exclusions: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dehors.appendingPathComponent("precieux").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: racine.appendingPathComponent("lien").path))
    }

    func testRacineEgaleAUneExclusionNEstPasTouchee() throws {
        try ecrire("a/f.bin", octets: 5000)
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [racine], exclusions: [racine]), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: racine.appendingPathComponent("a/f.bin").path))
    }

    func testParentDeLaRacineExclu() throws {
        try ecrire("Homebrew/f.bin", octets: 5000)
        let sousRacine = racine.appendingPathComponent("Homebrew")
        XCTAssertEqual(try SuppresseurContenu().vider(racines: [sousRacine], exclusions: [racine]), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sousRacine.appendingPathComponent("f.bin").path))
    }

    func testRacineLienSymboliqueRefusee() throws {
        let dehors = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_dehors_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dehors, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dehors) }
        try Data(repeating: 1, count: 80_000).write(to: dehors.appendingPathComponent("precieux"))
        let lien = racine.appendingPathComponent("lienRacine")
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: dehors)
        XCTAssertThrowsError(try SuppresseurContenu().vider(racines: [lien], exclusions: []))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dehors.appendingPathComponent("precieux").path))
    }

    func testTexteDesEchecsEnFrancais() {
        let texte = SuppresseurContenu.Echec.mesureImpossible.localizedDescription
        XCTAssertTrue(texte.contains("peut-être été supprimé"), texte)
        XCTAssertTrue(texte.contains("n'a pas pu être mesuré"), texte)
        XCTAssertFalse(texte.contains("MonitorApp"), texte)
        XCTAssertTrue(SuppresseurContenu.Echec.racineLienSymbolique("/x").localizedDescription.contains("lien symbolique"))
    }

    func testPubEtHuggingFaceGardentOutilsGlobauxEtJetons() throws {
        let e = Catalogue.standard(home: racine)
        try ecrire(".pub-cache/hosted/p/x.bin", octets: 3000)
        try ecrire(".pub-cache/git/g/x.bin", octets: 3000)
        try ecrire(".pub-cache/bin/x", octets: 100)
        try ecrire(".pub-cache/global_packages/y/z", octets: 100)
        try ecrire(".cache/huggingface/hub/m/w.bin", octets: 3000)
        try ecrire(".cache/huggingface/datasets/d/w.bin", octets: 3000)
        try ecrire(".cache/huggingface/xet/c/w.bin", octets: 3000)
        try ecrire(".cache/huggingface/token", octets: 50)
        for id in ["pubCache", "huggingface"] {
            let em = try XCTUnwrap(e.first { $0.id == id })
            _ = try SuppresseurContenu().vider(racines: em.racines, exclusions: em.exclusions)
        }
        func existe(_ c: String) -> Bool {
            FileManager.default.fileExists(atPath: racine.appendingPathComponent(c).path)
        }
        XCTAssertTrue(existe(".pub-cache/bin/x"))
        XCTAssertTrue(existe(".pub-cache/global_packages/y/z"))
        XCTAssertTrue(existe(".cache/huggingface/token"))
        for c in [".pub-cache/hosted/p/x.bin", ".pub-cache/git/g/x.bin",
                  ".cache/huggingface/hub/m/w.bin", ".cache/huggingface/datasets/d/w.bin",
                  ".cache/huggingface/xet/c/w.bin"] {
            XCTAssertFalse(existe(c), c)
        }
    }
}
