import XCTest
@testable import MonitorApp

final class LancementTests: XCTestCase {
    func testMesureAvantLeMinimumAttend() {
        XCTAssertFalse(Lancement.termine(aMesure: true, aEchoue: false, ecoule: 0.3))
    }

    func testMesureApresLeMinimumTermine() {
        XCTAssertTrue(Lancement.termine(aMesure: true, aEchoue: false, ecoule: 0.8))
    }

    func testEchecTermineAussitot() {
        XCTAssertTrue(Lancement.termine(aMesure: false, aEchoue: true, ecoule: 0.1))
    }

    func testRienAuBoutDeDixSecondesTermine() {
        XCTAssertTrue(Lancement.termine(aMesure: false, aEchoue: false, ecoule: 10))
        XCTAssertFalse(Lancement.termine(aMesure: false, aEchoue: false, ecoule: 9.9))
    }
}
