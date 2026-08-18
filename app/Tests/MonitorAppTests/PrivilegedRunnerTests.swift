import XCTest
@testable import MonitorApp

final class PrivilegedRunnerTests: XCTestCase {

    // La contrainte de securite de la spec 7, verifiee mecaniquement : la
    // commande elevee est une constante, elle ne peut pas contenir de donnee
    // venue de l'exterieur.
    func testLesCommandesSontDesConstantes() {
        for commande in PrivilegedRunner.Commande.allCases {
            let ligne = commande.ligneDeCommande
            XCTAssertFalse(ligne.contains("\\("), "interpolation dans : \(ligne)")
            XCTAssertTrue(ligne.hasPrefix("/"), "chemin non absolu : \(ligne)")
            XCTAssertFalse(ligne.contains(";"), "enchainement de commandes : \(ligne)")
            XCTAssertFalse(ligne.contains("&&"), "enchainement de commandes : \(ligne)")
            XCTAssertFalse(ligne.contains("`"), "substitution de commande : \(ligne)")
            XCTAssertFalse(ligne.contains("$("), "substitution de commande : \(ligne)")
        }
    }

    func testPurgeUtiliseLeCheminAbsoluDApple() {
        XCTAssertEqual(PrivilegedRunner.Commande.purge.ligneDeCommande,
                       "/usr/sbin/purge")
    }

    // Espion : meme piege qu'au jalon 1 (voir KillActionTests.Signaux). Les
    // fermetures de PrivilegedRunner sont @Sendable, donc Swift 6 en
    // concurrence stricte refuse d'y capturer un `var` mutable non protege.
    final class Espion: @unchecked Sendable {
        private let verrou = NSLock()
        private var _recues: [String] = []

        var recues: [String] {
            verrou.lock(); defer { verrou.unlock() }; return _recues
        }
        func recevoir(_ ligne: String) {
            verrou.lock(); _recues.append(ligne); verrou.unlock()
        }
    }

    // L'executeur est injecte : aucun test ne demande de privileges.
    func testExecutionDeleguee() throws {
        let espion = Espion()
        let runner = PrivilegedRunner { ligne in espion.recevoir(ligne); return "" }
        _ = try runner.executer(.purge)
        XCTAssertEqual(espion.recues, ["/usr/sbin/purge"])
    }

    func testEchecRemonte() {
        struct Boum: Error {}
        let runner = PrivilegedRunner { _ in throw Boum() }
        XCTAssertThrowsError(try runner.executer(.purge))
    }
}
