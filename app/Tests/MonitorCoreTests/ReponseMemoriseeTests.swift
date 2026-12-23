import XCTest
@testable import MonitorCore

final class ReponseMemoriseeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testGardeLaReponsePendantLaDuree() {
        var r = ReponseMemorisee<Bool>(duree: 30)
        var appels = 0
        XCTAssertEqual(r.lire(maintenant: t0) { appels += 1; return true }, true)
        XCTAssertEqual(r.lire(maintenant: t0 + 29) { appels += 1; return false }, true)
        XCTAssertEqual(appels, 1)
    }

    func testRedemandeApresLaDuree() {
        var r = ReponseMemorisee<Bool>(duree: 30)
        var appels = 0
        _ = r.lire(maintenant: t0) { appels += 1; return true }
        XCTAssertEqual(r.lire(maintenant: t0 + 30) { appels += 1; return false }, false)
        XCTAssertEqual(appels, 2)
    }

    func testUnEchecNEstJamaisGarde() {
        var r = ReponseMemorisee<Bool>(duree: 30)
        var appels = 0
        XCTAssertNil(r.lire(maintenant: t0) { appels += 1; return nil })
        XCTAssertEqual(r.lire(maintenant: t0 + 1) { appels += 1; return true }, true)
        XCTAssertEqual(appels, 2)
    }

    func testHorlogeQuiReculeRedemande() {
        var r = ReponseMemorisee<Bool>(duree: 30)
        var appels = 0
        _ = r.lire(maintenant: t0) { appels += 1; return true }
        _ = r.lire(maintenant: t0 - 5) { appels += 1; return true }
        XCTAssertEqual(appels, 2)
    }
}
