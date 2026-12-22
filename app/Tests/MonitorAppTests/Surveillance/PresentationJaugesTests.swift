import XCTest
@testable import MonitorApp
import MonitorCore

final class PresentationJaugesTests: XCTestCase {

    private func snapshot(
        cpu: CPUSample? = CPUSample(busy: 10, user: 6, system: 4, idle: 90),
        loadPercent: Int? = 12,
        memoire: Int? = 50,
        speedLimit: Int? = 100,
        level: ThrottleLevel? = .normal,
        diagnostics: [Diagnostic] = []
    ) -> Snapshot {
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: cpu,
            load: loadPercent.map { LoadSample(m1: 1, m5: 1, m15: 1, percent: $0, trend: .stable) },
            memory: memoire.map {
                MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024, compressedMB: 512, percent: $0)
            },
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: speedLimit, level: level,
                                     cause: speedLimit == nil ? nil : .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: diagnostics, verdict: .sain)
    }

    private func jauge(_ m: MesureJauge, _ s: Snapshot) -> JaugePresentee {
        ConstructionPresentation.jauges(snapshot: s, historiques: Historiques())
            .first { $0.mesure == m }!
    }

    func testMesureAbsenteDonneTiretSansFraction() {
        let s = snapshot(cpu: nil, memoire: nil, speedLimit: nil, level: nil)
        for m in [MesureJauge.cpu, .memoire, .bridage] {
            let j = jauge(m, s)
            XCTAssertEqual(j.valeur, "—", "\(m)")
            XCTAssertNil(j.fraction, "\(m)")
            XCTAssertNil(j.niveau, "\(m)")
        }
    }

    func testCinqJaugesDansLOrdre() {
        let js = ConstructionPresentation.jauges(snapshot: snapshot(), historiques: Historiques())
        XCTAssertEqual(js.map(\.titre), ["CPU", "CHARGE", "MÉMOIRE", "SWAP", "BRIDAGE"])
        XCTAssertEqual(jauge(.cpu, snapshot()).detail, "usr 6 · sys 4")
        XCTAssertEqual(jauge(.charge, snapshot()).detail, "1.00 pour 8 threads")
        XCTAssertEqual(jauge(.memoire, snapshot()).detail, "8192 / 16384 Mo")
    }

    func testEchellesFixes() {
        let a = jauge(.charge, snapshot(loadPercent: 100))
        XCTAssertEqual(a.fraction, 0.5)
        let b = jauge(.charge, snapshot(loadPercent: 250))
        XCTAssertEqual(b.fraction, 1.0)
        XCTAssertEqual(b.valeur, "250 %")
    }

    func testNiveauVientDesDiagnostics() {
        let crit = snapshot(memoire: 95, diagnostics: [Diagnostic(code: "mem_critical", severity: 3, message: "m")])
        XCTAssertEqual(jauge(.memoire, crit).niveau, .critique)
        XCTAssertEqual(jauge(.memoire, snapshot(memoire: 95)).niveau, .normal)
    }

    func testCPUToujoursNeutre() {
        let s = snapshot(cpu: CPUSample(busy: 99, user: 90, system: 9, idle: 1))
        XCTAssertNil(jauge(.cpu, s).niveau)
    }

    func testBridageSuitSonNiveau() {
        XCTAssertEqual(jauge(.bridage, snapshot(speedLimit: 50, level: .eleve)).niveau, .tendu)
    }

    func testDiagnosticsEtVerdict() {
        let s = snapshot(diagnostics: [Diagnostic(code: "x", severity: 9, message: "m")])
        XCTAssertEqual(ConstructionPresentation.diagnostics(s).first?.niveau, .critique)
        XCTAssertEqual(ConstructionPresentation.niveauVerdict(.tendu), .tendu)
    }
}
