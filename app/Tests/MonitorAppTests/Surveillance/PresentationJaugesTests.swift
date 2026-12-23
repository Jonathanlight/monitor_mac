import XCTest
@testable import MonitorApp
import MonitorCore

final class PresentationJaugesTests: XCTestCase {

    private func snapshot(
        cpu: CPUSample? = CPUSample(busy: 10, user: 6, system: 4, idle: 90),
        loadPercent: Int? = 12,
        memoire: Int? = 50,
        swapPercent: Int? = 0,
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
            swap: swapPercent.map { SwapSample(usedMB: 0, totalMB: 1024, percent: $0) },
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

    func testLibelleAccessibleDitLaMesureOuSonAbsence() {
        let absente = snapshot(cpu: nil, memoire: nil)
        XCTAssertEqual(jauge(.cpu, absente).libelleAccessible, "CPU, mesure absente")
        XCTAssertEqual(jauge(.memoire, absente).libelleAccessible, "Mémoire, mesure absente")
        let s = snapshot(cpu: CPUSample(busy: 42, user: 30, system: 12, idle: 58), loadPercent: 120)
        XCTAssertEqual(jauge(.cpu, s).libelleAccessible, "CPU, 42 %")
        XCTAssertEqual(jauge(.charge, s).libelleAccessible, "Charge, 120 %")
        XCTAssertEqual(jauge(.swap, s).libelleAccessible, "Swap, 0 %")
        XCTAssertEqual(jauge(.bridage, s).libelleAccessible, "Bridage, 100 %")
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

    func testVerdictCorrectEstNeutre() {
        // CORRECT (attention) n'alarme pas : ni le jaune d'attention, ni [!].
        XCTAssertEqual(ConstructionPresentation.niveauVerdict(.correct), .attention)
        XCTAssertTrue(Niveau.attention.verdictNeutre)
        for n in [Niveau.normal, .tendu, .critique] { XCTAssertFalse(n.verdictNeutre, "\(n)") }
        XCTAssertEqual(Niveau.normal.prefixeConsole, "[ok]")
        XCTAssertEqual(Niveau.attention.prefixeConsole, "[i]")
        XCTAssertEqual(Niveau.tendu.prefixeConsole, "[!]")
        XCTAssertEqual(Niveau.critique.prefixeConsole, "[!]")
    }

    func testCinqMesuresAbsentesDonnentTiretEtDetailsMuets() {
        let s = snapshot(cpu: nil, loadPercent: nil, memoire: nil, swapPercent: nil,
                         speedLimit: nil, level: nil)
        let attendus: [MesureJauge: String] = [
            .cpu: "host_statistics muet", .charge: "getloadavg muet",
            .memoire: "host_statistics64 muet", .swap: "vm.swapusage muet",
            .bridage: "IOPM muet"]
        for m in MesureJauge.allCases {
            let j = jauge(m, s)
            XCTAssertEqual(j.valeur, "—", "\(m)")
            XCTAssertNil(j.fraction, "\(m)")
            XCTAssertEqual(j.detail, attendus[m], "\(m)")
        }
    }

    func testChargeEtSwapPrennentLeurNiveauDesDiagnostics() {
        let charge = snapshot(diagnostics: [Diagnostic(code: "load_saturated", severity: 2, message: "m")])
        XCTAssertEqual(jauge(.charge, charge).niveau, .tendu)
        let chargeMax = snapshot(diagnostics: [Diagnostic(code: "load_max", severity: 3, message: "m")])
        XCTAssertEqual(jauge(.charge, chargeMax).niveau, .critique)
        let swap = snapshot(swapPercent: 90, diagnostics: [Diagnostic(code: "swap_critical", severity: 3, message: "m")])
        XCTAssertEqual(jauge(.swap, swap).niveau, .critique)
        let swapP = snapshot(swapPercent: 60, diagnostics: [Diagnostic(code: "swap_pressure", severity: 1, message: "m")])
        XCTAssertEqual(jauge(.swap, swapP).niveau, .attention)
    }

    func testNoteSwapEtMaximumParJauge() {
        XCTAssertEqual(
            ConstructionPresentation.noteSwap,
            "SWAP : macOS n'offre aucun moyen supporté de libérer le swap. "
            + "Seule la baisse de la pression mémoire y contribue, et le "
            + "swap déjà alloué ne rétrécit généralement qu'au redémarrage.")
        let js = ConstructionPresentation.jauges(snapshot: snapshot(), historiques: Historiques())
        XCTAssertEqual(js.map(\.maximum), [100, 200, 100, 100, 100])
    }
}
