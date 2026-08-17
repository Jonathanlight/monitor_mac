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

    private func exempleSnapshot() -> Snapshot {
        Snapshot(
            timestamp: Date(),
            ncpu: 8,
            os: "14.5",
            arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: LoadSample(m1: 1.0, m5: 1.2, m15: 1.1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 4096, totalMB: 16384, wiredMB: 1024,
                                  compressedMB: 512, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                      powerSource: .secteur,
                                      battery: BatterySample(percent: nil, condition: nil, cycles: nil)),
            processes: [],
            diagnostics: [],
            verdict: .sain
        )
    }

    // version, os et arch sont des proprietes de la machine (spec §4.1) : elles
    // doivent survivre a un aller-retour JSON comme n'importe quelle mesure.
    func testVersionOsArchSurviventAuRoundTrip() throws {
        let original = exempleSnapshot()
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertEqual(decoded.version, original.version)
        XCTAssertEqual(decoded.os, original.os)
        XCTAssertEqual(decoded.arch, original.arch)
    }

    // La seule valeur que le contrat autorise aujourd'hui est 1.
    func testVersionValautUnParDefaut() {
        XCTAssertEqual(exempleSnapshot().version, 1)
    }
}
