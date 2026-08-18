import XCTest
@testable import MonitorApp

final class CacheCleanerTests: XCTestCase {

    private var racine: URL!

    override func setUpWithError() throws {
        racine = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm_cache_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: racine,
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: racine)
    }

    private func ecrire(_ chemin: String, octets: Int) throws {
        let url = racine.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0, count: octets).write(to: url)
    }

    func testMesureAvantDeSupprimer() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try ecrire("appB/sous/fichier.bin", octets: 2000)
        let cleaner = CacheCleaner(racine: racine)
        XCTAssertEqual(cleaner.espaceRecuperable(), 3000)
        // La mesure ne supprime rien.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("appA/fichier.bin").path))
    }

    // Un cache vide doit rendre zero, pour que l'interface puisse desactiver le
    // bouton plutot que proposer de supprimer zero octet.
    func testCacheVideRendZero() {
        XCTAssertEqual(CacheCleaner(racine: racine).espaceRecuperable(), 0)
    }

    func testViderSupprimeEtRendCeQuiAEteLibere() throws {
        try ecrire("appA/fichier.bin", octets: 1500)
        let cleaner = CacheCleaner(racine: racine)
        let libere = try cleaner.vider()
        XCTAssertEqual(libere, 1500)
        XCTAssertEqual(cleaner.espaceRecuperable(), 0)
        // La racine elle-meme survit : on vide, on ne supprime pas le dossier.
        XCTAssertTrue(FileManager.default.fileExists(atPath: racine.path))
    }

    // Un fichier impossible a supprimer ne doit pas faire echouer le reste :
    // vider un cache est une operation opportuniste, pas une transaction.
    func testUnEchecPartielNArretePasLeReste() throws {
        try ecrire("appA/fichier.bin", octets: 500)
        try ecrire("appB/fichier.bin", octets: 700)
        let protege = racine.appendingPathComponent("appA")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: protege.path)
        defer { try? FileManager.default.setAttributes([.immutable: false],
                                                       ofItemAtPath: protege.path) }

        let libere = try CacheCleaner(racine: racine).vider()
        XCTAssertEqual(libere, 700, "le cache supprimable devait l'etre malgre l'autre")
    }

    // Le repertoire par defaut est celui de l'utilisateur, jamais /System ni
    // /Library (spec 16.8).
    func testRacineParDefautEstLeCacheUtilisateur() {
        let chemin = CacheCleaner.racineParDefaut().path
        XCTAssertTrue(chemin.hasSuffix("/Library/Caches"))
        XCTAssertFalse(chemin.hasPrefix("/System"))
        XCTAssertFalse(chemin.hasPrefix("/Library"))
    }
}
