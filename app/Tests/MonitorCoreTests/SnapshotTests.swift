import XCTest
@testable import MonitorCore

final class SnapshotTests: XCTestCase {

    // Les libelles ne sont pas cosmetiques : ils sont le contrat partage avec
    // monitor_mac.sh --json, dont la sortie sert de reference de validation.
    func testLibellesDesEnumerations() {
        XCTAssertEqual(LoadTrend.enHausse.rawValue, "en hausse")
        XCTAssertEqual(LoadTrend.enBaisse.rawValue, "en baisse")
        XCTAssertEqual(LoadTrend.stable.rawValue, "stable")

        XCTAssertEqual(ThrottleLevel.normal.rawValue, "normal")
        XCTAssertEqual(ThrottleLevel.modere.rawValue, "modere")
        XCTAssertEqual(ThrottleLevel.eleve.rawValue, "eleve")
        XCTAssertEqual(ThrottleLevel.critique.rawValue, "critique")

        XCTAssertEqual(ThrottleCause.aucun.rawValue, "aucun")
        XCTAssertEqual(ThrottleCause.chaleur.rawValue, "chaleur")
        XCTAssertEqual(ThrottleCause.alimentation.rawValue, "alimentation")
        XCTAssertEqual(ThrottleCause.inconnue.rawValue, "inconnue")

        XCTAssertEqual(PowerSource.secteur.rawValue, "secteur")
        XCTAssertEqual(PowerSource.batterie.rawValue, "batterie")
        XCTAssertEqual(PowerSource.inconnue.rawValue, "inconnue")

        XCTAssertEqual(VerdictLabel.sain.rawValue, "SAIN")
        XCTAssertEqual(VerdictLabel.correct.rawValue, "CORRECT")
        XCTAssertEqual(VerdictLabel.tendu.rawValue, "TENDU")
        XCTAssertEqual(VerdictLabel.surcharge.rawValue, "SURCHARGE")
    }

    func testNiveauDuVerdict() {
        XCTAssertEqual(VerdictLabel.sain.level, 0)
        XCTAssertEqual(VerdictLabel.correct.level, 1)
        XCTAssertEqual(VerdictLabel.tendu.level, 2)
        XCTAssertEqual(VerdictLabel.surcharge.level, 3)
    }

    // Une absence de mesure doit survivre a l'encodage : nil, pas zero.
    func testCapteurAbsentResteNil() throws {
        let b = BatterySample(percent: nil, condition: nil, cycles: nil)
        let data = try JSONEncoder().encode(b)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertTrue(obj?["percent"] is NSNull || obj?["percent"] == nil)
    }
}
