import XCTest
@testable import MonitorApp
import MonitorCore

@MainActor
final class EtatSurveillanceTests: XCTestCase {

    private func proc(_ pid: Int32) -> ProcessSample {
        ProcessSample(pid: pid, name: "p\(pid)", cpu: 1, memMB: 10, score: 1,
                      guilty: false, isProtected: false, isOwned: true)
    }

    /// Attend une condition au plus 2 s, sans sommeil fixe.
    private func attendre(_ condition: @MainActor () -> Bool) async {
        let limite = Date().addingTimeInterval(2)
        while !condition() && Date() < limite {
            await Task.yield()
        }
    }

    func testArretVerrouilleLaLignePuisDonneLeMessage() async {
        let etat = EtatSurveillance(arreter: { _ in
            Thread.sleep(forTimeInterval: 0.2)
            return .arrete(force: false)
        })
        let cible = proc(42)
        let tache = Task { await etat.lancerArret(cible) }
        await attendre { etat.pidsEnCours == [42] }
        XCTAssertEqual(etat.pidsEnCours, [42])
        XCTAssertNil(etat.messageArret)
        await tache.value
        XCTAssertTrue(etat.pidsEnCours.isEmpty)
        XCTAssertEqual(etat.messageArret, "p42 (PID 42) a été arrêté.")
    }

    func testDeuxArretsSeRecouvrent() async {
        let etat = EtatSurveillance(arreter: { cible in
            // A finit avant B.
            Thread.sleep(forTimeInterval: cible.pid == 1 ? 0.1 : 0.4)
            return .arrete(force: false)
        })
        let a = Task { await etat.lancerArret(proc(1)) }
        await attendre { etat.pidsEnCours == [1] }
        let b = Task { await etat.lancerArret(proc(2)) }
        await attendre { etat.pidsEnCours == [1, 2] }
        XCTAssertEqual(etat.pidsEnCours, [1, 2])
        await a.value
        XCTAssertEqual(etat.pidsEnCours, [2])
        await b.value
        XCTAssertTrue(etat.pidsEnCours.isEmpty)
    }

    func testPurgeAnnuleeSansMessage() async {
        let etat = EtatSurveillance(purger: { throw PrivilegedRunner.EchecDElevation.annuleParUtilisateur })
        await etat.lancerPurge()
        XCTAssertFalse(etat.purgeEnCours)
        XCTAssertNil(etat.messagePurgeErreur)
        XCTAssertNil(etat.messagePurgeSucces)
    }

    func testPurgeEchecStatut() async {
        let etat = EtatSurveillance(purger: { throw PrivilegedRunner.EchecDElevation.echecCommande(statut: 3) })
        await etat.lancerPurge()
        XCTAssertEqual(etat.messagePurgeErreur, "Échec de la libération de la mémoire (statut 3).")
        XCTAssertNil(etat.messagePurgeSucces)
    }
}
