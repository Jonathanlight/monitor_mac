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
        // L'espace reellement alloue depend du systeme de fichiers (taille de
        // bloc) et ne correspond pas forcement au nombre d'octets ecrits : on
        // le redemande plutot que de supposer une correspondance exacte, pour
        // que les tests restent vrais quel que soit le systeme de fichiers.
        let valeurs = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(valeurs.totalFileAllocatedSize ?? octets)
    }

    /// Rend la racine illisible pour la duree du test, puis restaure les
    /// droits : sans ca, ni la mesure ni la suppression ne peuvent voir quoi
    /// que ce soit — c'est exactement le cas « je n'ai pas pu regarder ».
    private func rendreRacineIllisible() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: racine.path)
    }

    func testMesureAvantDeSupprimer() throws {
        let tailleA = try ecrire("appA/fichier.bin", octets: 1000)
        let tailleB = try ecrire("appB/sous/fichier.bin", octets: 2000)
        let cleaner = CacheCleaner(racine: racine)
        XCTAssertEqual(cleaner.espaceDisqueRecuperable(), tailleA + tailleB)
        // La mesure ne supprime rien.
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: racine.appendingPathComponent("appA/fichier.bin").path))
    }

    // Un cache vide doit rendre zero, pour que l'interface puisse desactiver le
    // bouton plutot que proposer de supprimer zero octet.
    func testCacheVideRendZero() {
        XCTAssertEqual(CacheCleaner(racine: racine).espaceDisqueRecuperable(), 0)
    }

    // Une racine absente n'est pas une erreur : un cache deja vide, ou pas
    // encore cree par l'application concernee, se mesure et se vide sans
    // echec — comme un cache vide.
    func testRacineAbsenteNEstPasUneErreur() throws {
        let absente = racine.appendingPathComponent("nexistepas")
        let cleaner = CacheCleaner(racine: absente)
        XCTAssertEqual(cleaner.espaceDisqueRecuperable(), 0)
        XCTAssertEqual(try cleaner.vider(), 0)
    }

    func testViderSupprimeEtRendCeQuiAEteLibere() throws {
        let taille = try ecrire("appA/fichier.bin", octets: 1500)
        let cleaner = CacheCleaner(racine: racine)
        let libere = try cleaner.vider()
        XCTAssertEqual(libere, taille)
        XCTAssertEqual(cleaner.espaceDisqueRecuperable(), 0)
        // La racine elle-meme survit : on vide, on ne supprime pas le dossier.
        XCTAssertTrue(FileManager.default.fileExists(atPath: racine.path))
    }

    // Un fichier impossible a supprimer ne doit pas faire echouer le reste :
    // vider un cache est une operation opportuniste, pas une transaction.
    func testUnEchecPartielNArretePasLeReste() throws {
        try ecrire("appA/fichier.bin", octets: 500)
        let tailleB = try ecrire("appB/fichier.bin", octets: 700)
        let protege = racine.appendingPathComponent("appA")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: protege.path)
        defer { try? FileManager.default.setAttributes([.immutable: false],
                                                       ofItemAtPath: protege.path) }

        let libere = try CacheCleaner(racine: racine).vider()
        XCTAssertEqual(libere, tailleB, "le cache supprimable devait l'etre malgre l'autre")
    }

    // La mesure et la suppression doivent porter sur le meme ensemble,
    // fichiers caches compris : sinon la mesure sous-estime ce qui existe
    // vraiment (bouton desactive alors qu'il y a de la place a recuperer), ou
    // la confirmation annonce un chiffre different de ce qui est reellement
    // supprime.
    func testLaMesureEtLaSuppressionIncluentLesFichiersCaches() throws {
        try ecrire("appA/.cache-interne/fichier.bin", octets: 4096)
        try ecrire("appB/visible.bin", octets: 1024)
        let cleaner = CacheCleaner(racine: racine)

        let avant = try XCTUnwrap(cleaner.espaceDisqueRecuperable())
        XCTAssertGreaterThan(avant, 1024, "le fichier cache doit etre compte dans la mesure")

        let libere = try cleaner.vider()
        XCTAssertEqual(libere, avant, "tout ce qui a ete mesure doit avoir ete libere")
        XCTAssertEqual(cleaner.espaceDisqueRecuperable(), 0)
    }

    // Une racine devenue illisible n'est pas un cache vide : la mesure doit
    // dire « je n'ai pas pu regarder » (nil) et non zero, sinon l'interface
    // affiche « Vider les caches (Zéro octet) » et grise le bouton en
    // permanence sans jamais dire pourquoi (Ruling 32).
    func testUneRacineIllisibleRendUneMesureAbsente() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try rendreRacineIllisible()
        XCTAssertNil(CacheCleaner(racine: racine).espaceDisqueRecuperable())
    }

    // Un echec local plus bas dans l'arbre reste opportuniste, comme la
    // suppression : la mesure existe, elle est simplement partielle. Seul
    // l'echec sur la racine elle-meme rend la mesure absente.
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
        XCTAssertEqual(CacheCleaner(racine: racine).espaceDisqueRecuperable(), taille)
    }

    // Le coeur du Ruling 32 : un vidage qui n'a rien pu supprimer doit lever,
    // pas rendre 0. Rendre 0 fait afficher a l'interface son message de
    // succes — « Caches vidés : Zéro octet libérés » — apres une action
    // destructrice qui a echoue.
    func testUneRacineIllisibleFaitEchouerLeVidage() throws {
        try ecrire("appA/fichier.bin", octets: 1000)
        try rendreRacineIllisible()
        XCTAssertThrowsError(try CacheCleaner(racine: racine).vider()) { _ in }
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
