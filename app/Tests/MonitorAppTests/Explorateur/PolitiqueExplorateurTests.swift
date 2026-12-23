import XCTest
@testable import MonitorApp

final class PolitiqueExplorateurTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/test")
    var p: PolitiqueExplorateur {
        PolitiqueExplorateur(racine: home,
                             racinesCatalogue: Catalogue.standard(home: home).flatMap(\.racines))
    }

    func noeud(_ chemin: String, _ genre: GenreNoeud, racine: URL? = nil) -> Noeud {
        let url = chemin.isEmpty ? (racine ?? home) : (racine ?? home).appendingPathComponent(chemin)
        return noeud(url: url, genre)
    }

    func noeud(url: URL, _ genre: GenreNoeud) -> Noeud {
        Noeud(id: url.path, url: url, nom: url.lastPathComponent, genre: genre,
                     taille: 1, etat: .complet, minimum: false, enfants: [])
    }

    func testSshProtegeMaisSonContenuJetable() {
        XCTAssertEqual(p.action(pour: noeud(".ssh", .dossier)), .afficherSeulement(.elementCache))
        XCTAssertEqual(p.action(pour: noeud(".ssh/vieille_cle", .fichier)), .corbeille)
    }

    func testVmJetablePhotosNon() {
        XCTAssertEqual(p.action(pour: noeud("Documents/vm.utm", .paquet)), .corbeille)
        XCTAssertEqual(p.action(pour: noeud("Pictures/Photos Library.photoslibrary", .paquet)),
                       .afficherSeulement(.bibliotheque))
    }

    func testBibliothequeProtegeeQuelQueSoitLeGenre() {
        XCTAssertEqual(p.action(pour: noeud("Pictures/X.photoslibrary", .dossier)),
                       .afficherSeulement(.bibliotheque))
        XCTAssertEqual(p.action(pour: noeud("Music/Y.musiclibrary", .dossier)),
                       .afficherSeulement(.bibliotheque))
    }

    func testCatalogueAvantDossierStandard() {
        XCTAssertEqual(p.action(pour: noeud("Downloads", .dossier)), .gereParCatalogue)
        XCTAssertEqual(p.action(pour: noeud("Downloads/film.mkv", .fichier)), .corbeille)
    }

    func testLibraryDeuxNiveaux() {
        XCTAssertEqual(p.action(pour: noeud("Library/Application Support", .dossier)),
                       .afficherSeulement(.library))
        XCTAssertEqual(p.action(pour: noeud("Library/Application Support/VieilleApp", .dossier)),
                       .corbeille)
        XCTAssertEqual(p.action(pour: noeud("Library/Caches", .dossier)), .gereParCatalogue)
    }

    func testRacineEtStandard() {
        XCTAssertEqual(p.action(pour: noeud("", .dossier)), .afficherSeulement(.racine))
        XCTAssertEqual(p.action(pour: noeud("Desktop", .dossier)), .afficherSeulement(.dossierStandard))
        XCTAssertEqual(p.action(pour: noeud("Library", .dossier)), .afficherSeulement(.dossierStandard))
        XCTAssertEqual(p.action(pour: noeud("Desktop/projet", .dossier)), .corbeille)
    }

    func testRegroupementEtNuage() {
        XCTAssertEqual(p.action(pour: noeud("Desktop/#autres", .autres(nombre: 12))),
                       .afficherSeulement(.regroupement))
        XCTAssertEqual(p.action(pour: noeud("Documents/x.pdf", .nuage)), .afficherSeulement(.nuage))
    }

    func testRacineTemporaire() throws {
        let tmp = try dossierTemporaire()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("Library/X/Y"),
                                                withIntermediateDirectories: true)
        let pol = PolitiqueExplorateur(racine: tmp, racinesCatalogue: [])
        XCTAssertEqual(pol.action(pour: noeud("", .dossier, racine: tmp)), .afficherSeulement(.racine))
        XCTAssertEqual(pol.action(pour: noeud("Library/X", .dossier, racine: tmp)), .afficherSeulement(.library))
        XCTAssertEqual(pol.action(pour: noeud("Library/X/Y", .dossier, racine: tmp)), .corbeille)
    }

    func testHorsRacine() {
        XCTAssertEqual(p.action(pour: noeud(url: URL(fileURLWithPath: "/etc/hosts"), .fichier)),
                       .afficherSeulement(.horsRacine))
        XCTAssertEqual(p.action(pour: noeud(url: URL(fileURLWithPath: "/Users/testX/fichier"), .fichier)),
                       .afficherSeulement(.horsRacine))
    }

    func testLibraryXFrereEstUnDossierNormal() {
        XCTAssertEqual(p.action(pour: noeud("LibraryX", .dossier)), .corbeille)
        XCTAssertEqual(p.action(pour: noeud("Library/X", .dossier)), .afficherSeulement(.library))
    }

    func testSlashFinalIgnore() {
        XCTAssertEqual(p.action(pour: noeud(url: URL(fileURLWithPath: "/Users/test/.ssh/"), .dossier)),
                       .afficherSeulement(.elementCache))
        XCTAssertEqual(p.action(pour: noeud(url: URL(fileURLWithPath: "/Users/test/Desktop/projet/"), .dossier)),
                       .corbeille)
    }

    func testLienSymboliqueGardeLaProtection() throws {
        let tmp = try dossierTemporaire()
        let ailleurs = try dossierTemporaire()
        defer { try? FileManager.default.removeItem(at: tmp); try? FileManager.default.removeItem(at: ailleurs) }
        let fm = FileManager.default
        try fm.createDirectory(at: tmp.appendingPathComponent("autre"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: tmp.appendingPathComponent(".ssh"),
                                  withDestinationURL: tmp.appendingPathComponent("autre"))
        try fm.createSymbolicLink(at: tmp.appendingPathComponent("Documents"), withDestinationURL: ailleurs)
        let pol = PolitiqueExplorateur(racine: tmp, racinesCatalogue: [])
        XCTAssertEqual(pol.action(pour: noeud(".ssh", .dossier, racine: tmp)), .afficherSeulement(.elementCache))
        XCTAssertEqual(pol.action(pour: noeud("Documents", .dossier, racine: tmp)), .afficherSeulement(.dossierStandard))
    }

    func dossierTemporaire() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("politique-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testExplicationsNonVides() {
        let toutes: [RaisonProtection] = [.racine, .dossierStandard, .library, .elementCache,
                                          .bibliotheque, .regroupement, .nuage, .parcoursEnCours, .horsRacine]
        for r in toutes { XCTAssertFalse(r.explication.isEmpty) }
    }

    func testCorbeilleSystemeSeConstruit() {
        let c: Corbeille = CorbeilleSysteme()
        XCTAssertNotNil(c)
    }
}
