import XCTest
@testable import MonitorApp
@testable import MonitorCore

final class PrivilegedRunnerTests: XCTestCase {

    // La contrainte de securite de la spec 7, verifiee mecaniquement par
    // liste blanche : une liste noire ne peut que constater des symptomes
    // deja construits (une interpolation Swift ne laisse aucune trace de
    // "\(" dans la chaine resultante), donc seul un controle positif — le
    // format exact attendu — protege vraiment.
    func testLesCommandesSontDesConstantes() {
        for commande in PrivilegedRunner.Commande.allCases {
            let ligne = commande.ligneDeCommande
            XCTAssertTrue(ligne.range(of: "^/[A-Za-z0-9/._-]+$", options: .regularExpression) != nil,
                          "hors de la liste blanche : \(ligne)")
            XCTAssertFalse(ligne.contains(" "), "argument separe par une espace : \(ligne)")
        }
    }

    // La liste blanche est aussi la garde d'execution dans parOsascript :
    // ce test verifie qu'elle rejette bien espace, guillemet et pipe — les
    // trois failles que l'ancienne liste noire laissait passer.
    func testLaListeBlancheRejetteLesMetacaracteres() {
        XCTAssertFalse(PrivilegedRunner.Commande.estUneLigneSure("/usr/sbin/purge extra"),
                       "argument separe par une espace accepte a tort")
        XCTAssertFalse(PrivilegedRunner.Commande.estUneLigneSure("/usr/sbin/purge\""),
                       "guillemet accepte a tort")
        XCTAssertFalse(PrivilegedRunner.Commande.estUneLigneSure("/usr/sbin/purge|ls"),
                       "pipe accepte a tort")
        XCTAssertFalse(PrivilegedRunner.Commande.estUneLigneSure("relative/sans/slash"),
                       "chemin non absolu accepte a tort")
        XCTAssertTrue(PrivilegedRunner.Commande.estUneLigneSure("/usr/sbin/purge"),
                      "une ligne legitime doit passer")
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

    // La distinction des trois echecs d'elevation se joue dans `interpreter`,
    // fonction pure testee ici avec des SortieDetaillee construites a la
    // main : aucun de ces tests n'invoque un vrai osascript ni ne demande de
    // privileges.

    func testDistingueLAnnulationParLUtilisateur() {
        let sortie = GuardedProcess.SortieDetaillee(
            donnees: Data(), erreur: Data("User canceled. (-128)".utf8),
            statut: 1, delaiDepasse: false)
        XCTAssertThrowsError(try PrivilegedRunner.interpreter(sortie)) { erreur in
            XCTAssertEqual(erreur as? PrivilegedRunner.EchecDElevation, .annuleParUtilisateur)
        }
    }

    func testDistingueLeDelaiDepasse() {
        // Meme si un statut non nul est aussi present, le delai prime : c'est
        // lui qui raconte ce qui s'est reellement passe.
        let sortie = GuardedProcess.SortieDetaillee(
            donnees: Data(), erreur: Data(), statut: -1, delaiDepasse: true)
        XCTAssertThrowsError(try PrivilegedRunner.interpreter(sortie)) { erreur in
            XCTAssertEqual(erreur as? PrivilegedRunner.EchecDElevation, .delaiDepasse)
        }
    }

    func testDistingueLEchecDeCommande() {
        let sortie = GuardedProcess.SortieDetaillee(
            donnees: Data(), erreur: Data(), statut: 7, delaiDepasse: false)
        XCTAssertThrowsError(try PrivilegedRunner.interpreter(sortie)) { erreur in
            XCTAssertEqual(erreur as? PrivilegedRunner.EchecDElevation, .echecCommande(statut: 7))
        }
    }

    func testUnLancementImpossibleEstUnEchecDeCommande() {
        XCTAssertThrowsError(try PrivilegedRunner.interpreter(nil)) { erreur in
            XCTAssertEqual(erreur as? PrivilegedRunner.EchecDElevation, .echecCommande(statut: -1))
        }
    }

    func testInterpreterRendLaSortieQuandToutVaBien() throws {
        let sortie = GuardedProcess.SortieDetaillee(
            donnees: Data("ok".utf8), erreur: Data(), statut: 0, delaiDepasse: false)
        XCTAssertEqual(try PrivilegedRunner.interpreter(sortie), "ok")
    }
}
