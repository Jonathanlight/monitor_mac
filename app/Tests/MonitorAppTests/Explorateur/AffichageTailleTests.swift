import XCTest
@testable import MonitorApp

final class AffichageTailleTests: XCTestCase {
    private func noeud(genre: GenreNoeud = .dossier, taille: Int64 = 0, etat: EtatNoeud = .complet,
                       minimum: Bool = false, enfants: [Noeud] = []) -> Noeud {
        Noeud(id: "/x", url: URL(fileURLWithPath: "/x"), nom: "x", genre: genre,
              taille: taille, etat: etat, minimum: minimum, enfants: enfants)
    }

    func testEnCours() {
        XCTAssertEqual(AffichageTaille.texte(pour: noeud(etat: .enCours)), "Mesure en cours…")
    }

    func testJamaisMesureNeMontreAucunNombre() {
        let n = noeud(etat: .incomplet, minimum: true)
        XCTAssertTrue(AffichageTaille.estNonMesure(n))
        XCTAssertEqual(AffichageTaille.texte(pour: n), "Non mesuré")
    }

    func testIncompletMesureResteUnMinimum() {
        let texte = AffichageTaille.texte(pour: noeud(taille: 5_000_000, etat: .incomplet, minimum: true))
        XCTAssertTrue(texte.hasPrefix("≥ "), texte)
        XCTAssertFalse(AffichageTaille.estNonMesure(noeud(taille: 5_000_000, etat: .incomplet, minimum: true)))
    }

    func testIncompletAvecEnfantsNEstPasNonMesure() {
        let enfant = noeud(genre: .fichier, taille: 0)
        XCTAssertFalse(AffichageTaille.estNonMesure(noeud(etat: .incomplet, minimum: true, enfants: [enfant])))
    }

    func testEtatsSansTaille() {
        XCTAssertEqual(AffichageTaille.texte(pour: noeud(etat: .accesRefuse, minimum: true)), "Accès refusé par macOS")
        XCTAssertEqual(AffichageTaille.texte(pour: noeud(etat: .illisible, minimum: true)), "Taille inconnue")
        XCTAssertEqual(AffichageTaille.texte(pour: noeud(genre: .nuage)), "Stockage en ligne — non analysé")
    }

    func testNormalEtMinimum() {
        let normal = AffichageTaille.texte(pour: noeud(taille: 2_000_000))
        XCTAssertFalse(normal.hasPrefix("≥"))
        XCTAssertTrue(normal.contains("2"), normal)
        let mini = AffichageTaille.texte(pour: noeud(taille: 2_000_000, minimum: true))
        XCTAssertEqual(mini, "≥ " + normal)
    }

    func testNodeModulesIncompletAffichePlusGrandQue() {
        let complet = DossierNodeModules(id: "/r/p/node_modules", url: URL(fileURLWithPath: "/r/p/node_modules"),
                                         taille: 5_000_000, complet: true)
        let partiel = DossierNodeModules(id: "/r/p/node_modules", url: URL(fileURLWithPath: "/r/p/node_modules"),
                                         taille: 5_000_000, complet: false)
        XCTAssertFalse(AffichageTaille.texte(pour: complet).hasPrefix("≥"))
        XCTAssertEqual(AffichageTaille.texte(pour: partiel), "≥ " + AffichageTaille.texte(pour: complet))
    }

    func testCheminProjetRelatifSansNodeModules() {
        XCTAssertEqual(AffichageTaille.cheminProjet(id: "/r/a/b/node_modules", racineId: "/r"), "a/b")
        XCTAssertEqual(AffichageTaille.cheminProjet(id: "/r/node_modules", racineId: "/r"), "~")
    }

    func testTitreToutAccordEnNombre() {
        let x = AffichageTaille.texte(octets: 5_000_000)
        XCTAssertEqual(AffichageTaille.titreTout(nombre: 1, octets: 5_000_000),
                       "Mettre 1 dossier node_modules (\(x)) à la Corbeille ?")
        XCTAssertEqual(AffichageTaille.titreTout(nombre: 3, octets: 5_000_000),
                       "Mettre 3 dossiers node_modules (\(x)) à la Corbeille ?")
    }

    func testLibelleSansTailleSiTotalNul() {
        XCTAssertEqual(AffichageTaille.libelleNodeModules(nombre: 2, octets: 0), "node_modules (2)")
        XCTAssertTrue(AffichageTaille.libelleNodeModules(nombre: 2, octets: 5_000_000).contains(" — "))
    }

    func testLibelleAvecDossiersPartiels() {
        let x = AffichageTaille.texte(octets: 5_000_000)
        XCTAssertEqual(AffichageTaille.libelleNodeModules(nombre: 3, octets: 5_000_000, complets: 2),
                       "node_modules (3, dont 2 complets) — \(x)")
        XCTAssertEqual(AffichageTaille.libelleNodeModules(nombre: 3, octets: 0, complets: 1),
                       "node_modules (3, dont 1 complet)")
        XCTAssertEqual(AffichageTaille.libelleNodeModules(nombre: 3, octets: 5_000_000, complets: 3),
                       "node_modules (3) — \(x)")
    }
}
