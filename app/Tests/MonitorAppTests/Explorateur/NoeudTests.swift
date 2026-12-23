import XCTest
@testable import MonitorApp

final class NoeudTests: XCTestCase {
    func id(_ chemin: String) -> String { "/" + chemin }

    func noeud(_ chemin: String, _ taille: Int64, etat: EtatNoeud = .complet) -> Noeud {
        Noeud(id: id(chemin), url: URL(fileURLWithPath: "/" + chemin),
              nom: (chemin as NSString).lastPathComponent, genre: .fichier, taille: taille,
              etat: etat, minimum: etat != .complet, enfants: [])
    }

    /// Construit un arbre : valeur Int = fichier, dictionnaire = dossier. Les cles sont des chemins relatifs complets.
    func arbre(_ contenu: [String: Any]) -> Noeud {
        func enfants(_ d: [String: Any]) -> [Noeud] {
            d.map { cle, v -> Noeud in
                if let t = v as? Int { return noeud(cle, Int64(t)) }
                let sous = enfants(v as! [String: Any])
                return Noeud(id: id(cle), url: URL(fileURLWithPath: "/" + cle),
                             nom: (cle as NSString).lastPathComponent, genre: .dossier,
                             taille: sous.reduce(0) { $0 + $1.taille }, etat: .complet,
                             minimum: false, enfants: sous.sorted { $0.taille > $1.taille })
            }.sorted { $0.taille > $1.taille }
        }
        let e = enfants(contenu)
        return Noeud(id: "/", url: URL(fileURLWithPath: "/"), nom: "/", genre: .dossier,
                     taille: e.reduce(0) { $0 + $1.taille }, etat: .complet, minimum: false, enfants: e)
    }

    func testRetirerSoustraitDeTousLesAncetres() {
        var r = arbre(["a": ["a/b": ["a/b/gros": 300]], "c": 200])
        XCTAssertEqual(r.retirer(id: id("a/b/gros")), 300)
        XCTAssertEqual(r.taille, 200)
        XCTAssertEqual(r.descendant(chemin: [id("a")])?.taille, 0)
        XCTAssertEqual(r.descendant(chemin: [id("a"), id("a/b")])?.taille, 0)
    }

    func testRetirerInconnuRendNil() {
        var r = arbre(["c": 200])
        XCTAssertNil(r.retirer(id: "/nexiste"))
        XCTAssertEqual(r.taille, 200)
    }

    func testRemplacerEnfantRetrieEtPropageMinimum() {
        var r = arbre(["a": 100, "b": 50])
        r.remplacerEnfant(noeud("b", 500, etat: .accesRefuse))
        XCTAssertEqual(r.enfants.map(\.nom), ["b", "a"])
        XCTAssertEqual(r.taille, 600)
        XCTAssertTrue(r.minimum)
    }

    func testDescendantParChemin() {
        let r = arbre(["a": ["a/b": ["a/b/f": 5]], "c": 1])
        XCTAssertEqual(r.descendant(chemin: [])?.id, "/")
        XCTAssertEqual(r.descendant(chemin: [id("a"), id("a/b")])?.id, id("a/b"))
        XCTAssertNil(r.descendant(chemin: [id("a"), id("c")]))
        XCTAssertNil(r.descendant(chemin: [id("zzz")]))
    }

    func testEstNavigable() {
        let r = arbre(["a": ["a/b": 5], "c": 1])
        XCTAssertTrue(r.estNavigable)
        XCTAssertTrue(r.descendant(chemin: [id("a")])!.estNavigable)
        XCTAssertFalse(r.descendant(chemin: [id("c")])!.estNavigable)
        var vide = r.descendant(chemin: [id("a")])!
        vide.enfants = []
        XCTAssertFalse(vide.estNavigable)
        var refuse = r
        refuse.etat = .accesRefuse
        XCTAssertFalse(refuse.estNavigable)
        refuse.etat = .incomplet
        XCTAssertTrue(refuse.estNavigable)
    }

    func testRetirerRecalculeMinimum() {
        var r = arbre(["a": ["a/b": 5, "a/c": 3]])
        r.remplacerEnfant({
            var a = r.enfants[0]
            a.remplacerEnfant(noeud("a/b", 5, etat: .illisible))
            return a
        }())
        XCTAssertTrue(r.minimum)
        _ = r.retirer(id: id("a/b"))
        XCTAssertFalse(r.minimum)
        XCTAssertEqual(r.taille, 3)
    }

    func testRetirerRetrieLesAncetres() {
        var r = arbre(["a": ["a/b": ["a/b/gros": 300]], "c": 200])
        _ = r.retirer(id: id("a/b/gros"))
        XCTAssertEqual(r.enfants.map(\.nom), ["c", "a"])
    }

    func testTieBreakParNom() {
        var r = arbre(["z": 10, "b": 10])
        r.remplacerEnfant(noeud("m", 10))
        XCTAssertEqual(r.enfants.map(\.nom), ["b", "m", "z"])
        _ = r.retirer(id: id("b"))
        XCTAssertEqual(r.enfants.map(\.nom), ["m", "z"])
    }

    func testRemplacerEnfantInconnuAjoute() {
        var r = arbre(["a": 100])
        r.remplacerEnfant(noeud("n", 40))
        XCTAssertEqual(r.enfants.map(\.nom), ["a", "n"])
        XCTAssertEqual(r.taille, 140)
    }

    func testAssemblerSommeTrieEtCalculeMinimum() {
        let d = Noeud.assembler(id: "/d", url: URL(fileURLWithPath: "/d"), nom: "d", genre: .dossier,
                                etat: .complet,
                                enfants: [noeud("d/z", 10), noeud("d/a", 10), noeud("d/g", 50)])
        XCTAssertEqual(d.taille, 70)
        XCTAssertEqual(d.enfants.map(\.nom), ["g", "a", "z"])
        XCTAssertFalse(d.minimum)
        let r = Noeud.assembler(id: "/r", url: URL(fileURLWithPath: "/r"), nom: "r", genre: .dossier,
                                etat: .complet, enfants: [noeud("r/x", 5, etat: .accesRefuse)])
        XCTAssertTrue(r.minimum)
        let i = Noeud.assembler(id: "/i", url: URL(fileURLWithPath: "/i"), nom: "i", genre: .dossier,
                                etat: .incomplet, enfants: [])
        XCTAssertTrue(i.minimum)
        XCTAssertEqual(i.taille, 0)
    }
    // MARK: - Soustraction fondue

    /// Racine "/" > A (dossier) > [gros 380, Autres 120 nombre n] ; plus "c" 100 a la racine.
    func arbreAvecAutres(autres: Int64, nombre: Int) -> Noeud {
        let autresNoeud = Noeud(id: id("a") + "#autres", url: URL(fileURLWithPath: "/a"),
                                nom: Parcoureur.nomAutres, genre: .autres(nombre: nombre),
                                taille: autres, etat: .complet, minimum: false, enfants: [])
        let a = Noeud.assembler(id: id("a"), url: URL(fileURLWithPath: "/a"), nom: "a", genre: .dossier,
                                etat: .complet, enfants: [noeud("a/gros", 380), autresNoeud])
        return Noeud.assembler(id: "/", url: URL(fileURLWithPath: "/"), nom: "/", genre: .dossier,
                               etat: .complet, enfants: [a, noeud("c", 100)])
    }

    func testSoustraireFonduReduitAutresEtAncetres() throws {
        var r = arbreAvecAutres(autres: 120, nombre: 3)
        XCTAssertEqual(r.descendant(chemin: [id("a")])?.taille, 500)
        XCTAssertEqual(r.taille, 600)

        XCTAssertTrue(r.soustraireFondu(ancetreId: id("a"), octets: 40))

        let a = try XCTUnwrap(r.descendant(chemin: [id("a")]))
        XCTAssertEqual(a.taille, 460)
        let autres = try XCTUnwrap(a.enfants.first { $0.id == id("a") + "#autres" })
        XCTAssertEqual(autres.taille, 80)
        XCTAssertEqual(autres.genre, .autres(nombre: 2))
        XCTAssertEqual(r.taille, 560)
        XCTAssertEqual(a.enfants.first?.nom, "gros")
    }

    func testSoustraireFonduRetireAutresAZero() throws {
        var r = arbreAvecAutres(autres: 120, nombre: 1)
        XCTAssertTrue(r.soustraireFondu(ancetreId: id("a"), octets: 120))
        let a = try XCTUnwrap(r.descendant(chemin: [id("a")]))
        XCTAssertEqual(a.taille, 380)
        XCTAssertEqual(a.enfants.map(\.id), [id("a/gros")])
        XCTAssertEqual(r.taille, 480)
    }

    func testSoustraireFonduIndirectGardeLeNombre() throws {
        // L'element fondu est le projet parent du node_modules : il reste, plus petit.
        var r = arbreAvecAutres(autres: 120, nombre: 3)
        XCTAssertTrue(r.soustraireFondu(ancetreId: id("a"), octets: 40, fonduDirect: false))
        let autres = try XCTUnwrap(r.descendant(chemin: [id("a")])?.enfants.first { $0.genre != .fichier })
        XCTAssertEqual(autres.taille, 80)
        XCTAssertEqual(autres.genre, .autres(nombre: 3))
        XCTAssertEqual(r.taille, 560)
    }

    func testSoustraireFonduRacineEtRetri() throws {
        // Ancetre = racine, sans « Autres » : seule la racine change.
        var r = arbreAvecAutres(autres: 120, nombre: 3)
        XCTAssertTrue(r.soustraireFondu(ancetreId: "/", octets: 10))
        XCTAssertEqual(r.taille, 590)
        XCTAssertEqual(r.descendant(chemin: [id("a")])?.taille, 500)
        // Les ancetres sont re-tries : a (500 -> 400) passe sous c (450).
        r.remplacerEnfant(noeud("c", 450))
        XCTAssertEqual(r.enfants.map(\.nom), ["a", "c"])
        XCTAssertTrue(r.soustraireFondu(ancetreId: id("a"), octets: 100))
        XCTAssertEqual(r.enfants.map(\.nom), ["c", "a"])
        XCTAssertEqual(r.taille, 850)
    }

    func testSoustraireFonduAncetreInconnu() {
        var r = arbreAvecAutres(autres: 120, nombre: 3)
        let avant = r
        XCTAssertFalse(r.soustraireFondu(ancetreId: id("zzz"), octets: 40))
        XCTAssertFalse(r.soustraireFondu(ancetreId: id("a") + "#autres", octets: 40))
        XCTAssertEqual(r, avant)
    }

    func testAncetreConserveParComposant() {
        let r = arbre(["r": ["r/a": ["r/a/b": ["r/a/b/f": 5]], "r/z": 1]])
        XCTAssertEqual(r.ancetreConserve(de: id("r/a/bc")), id("r/a"))
        XCTAssertEqual(r.ancetreConserve(de: id("r/a/bc/node_modules")), id("r/a"))
        XCTAssertEqual(r.ancetreConserve(de: id("r/a/b/node_modules")), id("r/a/b"))
        XCTAssertEqual(r.ancetreConserve(de: id("r/a/b")), id("r/a/b"))
        XCTAssertEqual(r.ancetreConserve(de: id("rr/x")), "/")
        let sousR = r.descendant(chemin: [id("r")])!
        XCTAssertNil(sousR.ancetreConserve(de: id("rr/x")))
        XCTAssertNil(sousR.ancetreConserve(de: id("q")))
    }
}
