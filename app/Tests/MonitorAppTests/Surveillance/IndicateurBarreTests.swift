import Combine
import XCTest
@testable import MonitorApp
import MonitorCore

@MainActor
final class IndicateurBarreTests: XCTestCase {

    private func snapshot(cpu: Double? = 12.4, memoire: Int? = 54,
                          diagnostics: [Diagnostic] = []) -> Snapshot {
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: cpu.map { CPUSample(busy: $0, user: $0, system: 0, idle: 100 - $0) },
            load: nil,
            memory: memoire.map {
                MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024, compressedMB: 512, percent: $0)
            },
            swap: nil,
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: diagnostics, verdict: .surcharge)
    }

    private func diag(_ code: String, _ severite: Int) -> Diagnostic {
        Diagnostic(code: code, severity: severite, message: code)
    }

    func testChiffresArrondisEtVerdictSainSansDiagnostic() {
        let e = IndicateurBarre.etat(snapshot(cpu: 12.6, memoire: 54))
        XCTAssertEqual(e, .init(cpu: 13, memoire: 54, verdict: .sain))
    }

    func testVerdictIgnoreLesDiagnosticsDeProcessus() {
        let s = snapshot(diagnostics: [diag("guilty_procs", 2), diag("procs_unavailable", 1),
                                       diag("swap_pressure", 1)])
        XCTAssertEqual(IndicateurBarre.etat(s).verdict, .correct)
    }

    func testVerdictSuitLaPireJauge() {
        let s = snapshot(diagnostics: [diag("swap_critical", 3), diag("load_high", 2)])
        XCTAssertEqual(IndicateurBarre.etat(s).verdict, .surcharge)
    }

    func testMesureAbsenteResteAbsente() {
        let e = IndicateurBarre.etat(snapshot(cpu: nil, memoire: nil))
        XCTAssertNil(e.cpu)
        XCTAssertNil(e.memoire)
    }

    func testEchecEffaceLesChiffres() {
        let i = IndicateurBarre()
        i.recevoir(snapshot())
        XCTAssertNotNil(i.etat.cpu)
        i.recevoir(nil)
        XCTAssertEqual(i.etat, .vide)
    }

    func testPasDePublicationSiRienNeChange() {
        let i = IndicateurBarre()
        var publications = 0
        let abonnement = i.objectWillChange.sink { publications += 1 }
        i.recevoir(snapshot(cpu: 12.2))
        i.recevoir(snapshot(cpu: 11.8))
        withExtendedLifetime(abonnement) {}
        XCTAssertEqual(publications, 1)
    }
}
