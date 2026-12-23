import Combine
import XCTest
@testable import MonitorApp
import MonitorCore

/// Source minimale pour compter les publications : chaque instantane porte
/// un CPU croissant, pour distinguer les tours.
private final class SourceComptee: MetricsSource, @unchecked Sendable {
    private let verrou = NSLock()
    private var tours = 0

    var nombreDeTours: Int { verrou.lock(); defer { verrou.unlock() }; return tours }

    func snapshot() throws -> Snapshot {
        verrou.lock(); tours += 1; let n = tours; verrou.unlock()
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: Double(n), user: Double(n), system: 0, idle: 100 - Double(n)),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024,
                                 compressedMB: 512, percent: 50),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [Diagnostic(code: "all_clear", severity: 0, message: "ok")],
            verdict: .sain)
    }

    func refreshProcesses() throws {}
}

@MainActor
final class SamplerPublicationTests: XCTestCase {

    private func attendre(delaiMax: TimeInterval = 5.0, _ condition: () -> Bool) async -> Bool {
        let echeance = Date().addingTimeInterval(delaiMax)
        while Date() < echeance {
            if condition() { return true }
            try? await Task.sleep(for: .seconds(0.005))
        }
        return condition()
    }

    func testUneSeuleNotificationParTour() async {
        let source = SourceComptee()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        var notifications = 0
        let abonnement = sampler.objectWillChange.sink { notifications += 1 }
        sampler.start()
        let atteint = await attendre { sampler.cpuHistory.count >= 4 }
        sampler.stop()
        abonnement.cancel()
        XCTAssertTrue(atteint)
        // Un tour publie = une notification, pas une par propriete (sept avant).
        let tours = sampler.cpuHistory.count
        XCTAssertLessThanOrEqual(notifications, tours + 1)
        XCTAssertGreaterThanOrEqual(notifications, tours - 1)
    }

    func testSuspenduAucuneNotificationMaisLaCollecteContinue() async {
        let source = SourceComptee()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.affichageSuspendu = true
        var notifications = 0
        let abonnement = sampler.objectWillChange.sink { notifications += 1 }
        sampler.start()
        let atteint = await attendre { sampler.cpuHistory.count >= 4 }
        sampler.stop()
        abonnement.cancel()
        XCTAssertTrue(atteint, "l'historique doit continuer de se remplir pendant la suspension")
        XCTAssertNotNil(sampler.latest)
        XCTAssertEqual(notifications, 0)
    }

    func testReprendreNotifieUneFoisAvecLEtatCourant() async {
        let source = SourceComptee()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.affichageSuspendu = true
        sampler.start()
        _ = await attendre { sampler.cpuHistory.count >= 2 }
        sampler.stop()
        var notifications = 0
        let abonnement = sampler.objectWillChange.sink { notifications += 1 }
        sampler.affichageSuspendu = false
        abonnement.cancel()
        XCTAssertEqual(notifications, 1)
        // Reprendre une seconde fois sans changement ne notifie rien.
        let second = sampler.objectWillChange.sink { notifications += 1 }
        sampler.affichageSuspendu = false
        second.cancel()
        XCTAssertEqual(notifications, 1)
    }
}
