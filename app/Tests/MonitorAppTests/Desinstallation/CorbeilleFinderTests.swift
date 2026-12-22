import XCTest
@testable import MonitorApp

final class CorbeilleFinderTests: XCTestCase {

    /// Executeur factice : enregistre les arguments, ne lance jamais osascript.
    final class Espion: @unchecked Sendable {
        private let verrou = NSLock()
        private var _appels: [[String]] = []
        let reponse: SortieOutil?
        init(_ reponse: SortieOutil? = SortieOutil(sortie: "", statut: 0, delaiDepasse: false)) {
            self.reponse = reponse
        }
        var appels: [[String]] { verrou.lock(); defer { verrou.unlock() }; return _appels }
        func executeur() -> @Sendable ([String]) -> SortieOutil? {
            return { [self] args in
                verrou.lock(); _appels.append(args); verrou.unlock()
                return reponse
            }
        }
    }

    /// nil = succes, sinon l'echec (Void n'est pas Equatable).
    private func issue(_ r: Result<Void, EchecLot>) -> EchecLot? {
        if case .failure(let e) = r { return e }
        return nil
    }

    private func sortieEchec(_ erreur: String, statut: Int32 = 1) -> SortieOutil {
        SortieOutil(sortie: "", statut: statut, delaiDepasse: false, erreur: erreur)
    }

    func testScriptConstantSansInterpolation() {
        let script = CorbeilleFinder.script
        XCTAssertFalse(script.isEmpty)
        for ligne in script {
            XCTAssertFalse(ligne.contains("\\("))
            XCTAssertFalse(ligne.contains("/Users"))
        }
        XCTAssertEqual(script.first, "on run argv")
        XCTAssertEqual(script.last, "end run")
        XCTAssertFalse(script.joined().contains("administrator"))
    }

    func testArgumentsScriptEnEPuisCheminsEnFin() {
        let espion = Espion()
        let urls = [URL(fileURLWithPath: "/Library/A b"), URL(fileURLWithPath: "/Library/C")]
        XCTAssertNil(issue(CorbeilleFinder(executeur: espion.executeur()).jeterLot(urls)))
        XCTAssertEqual(espion.appels.count, 1)
        let args = espion.appels[0]
        var attendu: [String] = []
        for l in CorbeilleFinder.script { attendu += ["-e", l] }
        attendu += ["/Library/A b", "/Library/C"]
        XCTAssertEqual(args, attendu)
    }

    func testCheminHostileArriveIntactEtHorsDuScript() {
        let hostile = "/tmp/a\"; do shell script \"rm -rf /\" \"b"
        let espion = Espion()
        _ = CorbeilleFinder(executeur: espion.executeur()).jeterLot([URL(fileURLWithPath: hostile)])
        let args = espion.appels[0]
        XCTAssertEqual(args.last, hostile)
        XCTAssertEqual(args.filter { $0 == hostile }.count, 1)
        for (i, a) in args.enumerated() where i < args.count - 1 && a != "-e" {
            XCTAssertFalse(a.contains("rm -rf"))
        }
        XCTAssertFalse(CorbeilleFinder.script.joined().contains("rm -rf"))
    }

    func testLotVideSansAppel() {
        let espion = Espion()
        XCTAssertNil(issue(CorbeilleFinder(executeur: espion.executeur()).jeterLot([])))
        XCTAssertTrue(espion.appels.isEmpty)
    }

    func testCheminNonAbsoluRefuseSansAppel() {
        let espion = Espion()
        let r = CorbeilleFinder(executeur: espion.executeur())
            .jeterLot([URL(fileURLWithPath: "/Library/ok"), URL(string: "relatif/x")!])
        XCTAssertEqual(issue(r), .echec("chemin non absolu"))
        XCTAssertTrue(espion.appels.isEmpty)
    }

    func testClassement1743() {
        let e = Espion(sortieEchec("execution error: Not authorized to send Apple events to Finder. (-1743)"))
        XCTAssertEqual(issue(CorbeilleFinder(executeur: e.executeur()).jeterLot([URL(fileURLWithPath: "/x")])), .autorisationRefusee)
    }

    func testClassement128() {
        let e = Espion(sortieEchec("execution error: User canceled. (-128)"))
        XCTAssertEqual(issue(CorbeilleFinder(executeur: e.executeur()).jeterLot([URL(fileURLWithPath: "/x")])), .annule)
    }

    func testAutreEchecPremiereLigne() {
        let e = Espion(sortieEchec("boum"))
        XCTAssertEqual(issue(CorbeilleFinder(executeur: e.executeur()).jeterLot([URL(fileURLWithPath: "/x")])), .echec("boum"))
    }

    func testIntrouvable() {
        let e = Espion(nil)
        XCTAssertEqual(issue(CorbeilleFinder(executeur: e.executeur()).jeterLot([URL(fileURLWithPath: "/x")])), .echec("osascript introuvable"))
    }

    func testDelaiDepasseEstUnEchec() {
        let e = Espion(SortieOutil(sortie: "", statut: 0, delaiDepasse: true))
        guard case .echec? = issue(CorbeilleFinder(executeur: e.executeur()).jeterLot([URL(fileURLWithPath: "/x")]))
        else { return XCTFail("attendu echec") }
    }
}
