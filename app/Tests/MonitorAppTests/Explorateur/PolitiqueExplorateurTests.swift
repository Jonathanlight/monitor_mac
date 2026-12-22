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
        return Noeud(id: url.path, url: url, nom: url.lastPathComponent, genre: genre,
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

    func testRacineTemporaireAvecLiensSymboliques() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("politique-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("Library/X/Y"),
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pol = PolitiqueExplorateur(racine: tmp, racinesCatalogue: [])
        XCTAssertEqual(pol.action(pour: noeud("", .dossier, racine: tmp)), .afficherSeulement(.racine))
        XCTAssertEqual(pol.action(pour: noeud("Library/X", .dossier, racine: nil).withURL(tmp.appendingPathComponent("Library/X"))),
                       .afficherSeulement(.library))
        XCTAssertEqual(pol.action(pour: noeud("Library/X/Y", .dossier).withURL(tmp.appendingPathComponent("Library/X/Y"))),
                       .corbeille)
    }

    func testExplicationsNonVides() {
        let toutes: [RaisonProtection] = [.racine, .dossierStandard, .library, .elementCache,
                                          .bibliotheque, .regroupement, .nuage, .parcoursEnCours]
        for r in toutes { XCTAssertFalse(r.explication.isEmpty) }
    }

    func testCorbeilleSystemeSeConstruit() {
        let c: Corbeille = CorbeilleSysteme()
        XCTAssertNotNil(c)
    }
}

private extension Noeud {
    func withURL(_ u: URL) -> Noeud {
        Noeud(id: u.path, url: u, nom: u.lastPathComponent, genre: genre, taille: taille,
              etat: etat, minimum: minimum, enfants: enfants)
    }
}
