import XCTest
@testable import MonitorApp
import MonitorCore

/// Source qui compte ses deux verbes, et peut echouer sur demande.
private final class SourceLegere: MetricsSource, @unchecked Sendable {
    private let verrou = NSLock()
    private var snapshots = 0
    private var refreshs = 0
    private var enEchec = false
    private var oublis = 0
    private var enCours = 0
    private var enCoursMax = 0
    private var duree: TimeInterval = 0

    var snapshotCount: Int { verrou.lock(); defer { verrou.unlock() }; return snapshots }
    var refreshCount: Int { verrou.lock(); defer { verrou.unlock() }; return refreshs }
    var oubliCount: Int { verrou.lock(); defer { verrou.unlock() }; return oublis }
    /// Collectes simultanees au plus fort : plus d'une est un defaut.
    var simultaneesMax: Int { verrou.lock(); defer { verrou.unlock() }; return enCoursMax }
    func echouer(_ oui: Bool) { verrou.lock(); enEchec = oui; verrou.unlock() }
    func durer(_ secondes: TimeInterval) { verrou.lock(); duree = secondes; verrou.unlock() }

    struct Panne: Error {}

    func oublierProcessus() {
        verrou.lock(); oublis += 1; verrou.unlock()
    }

    func snapshot() throws -> Snapshot {
        verrou.lock()
        snapshots += 1; let echec = enEchec; let attente = duree
        enCours += 1; enCoursMax = max(enCoursMax, enCours)
        verrou.unlock()
        if attente > 0 { Thread.sleep(forTimeInterval: attente) }
        verrou.lock(); enCours -= 1; verrou.unlock()
        if echec { throw Panne() }
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 20, user: 15, system: 5, idle: 80),
            load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [], verdict: .sain)
    }

    func refreshProcesses() throws {
        verrou.lock(); refreshs += 1; verrou.unlock()
    }
}

@MainActor
final class SamplerModeLegerTests: XCTestCase {

    private func attendre(delaiMax: TimeInterval = 5.0, _ condition: () -> Bool) async -> Bool {
        let echeance = Date().addingTimeInterval(delaiMax)
        while Date() < echeance {
            if condition() { return true }
            try? await Task.sleep(for: .seconds(0.005))
        }
        return condition()
    }

    func testModeLegerNeReleveAucunProcessus() async throws {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.modeLeger = true
        sampler.start()
        // Hors mode leger, l'horloge des processus releve des le depart.
        let premierTour = await attendre { source.snapshotCount >= 1 }
        try await Task.sleep(for: .seconds(0.5))
        sampler.stop()
        XCTAssertTrue(premierTour)
        XCTAssertEqual(source.refreshCount, 0)
    }

    func testModeLegerEspaceLesJauges() async throws {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.modeLeger = true
        sampler.start()
        _ = await attendre { source.snapshotCount >= 1 }
        try await Task.sleep(for: .seconds(1))
        sampler.stop()
        // A 50 ms, une seconde en ferait une vingtaine ; a 5 s, une seule.
        XCTAssertEqual(source.snapshotCount, 1)
    }

    func testSortieDuModeLegerRelanceAussitot() async {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.modeLeger = true
        sampler.start()
        _ = await attendre { source.snapshotCount >= 1 }
        sampler.modeLeger = false
        // Sans relance, les deux horloges dormiraient encore 5 s.
        let relance = await attendre(delaiMax: 1) {
            source.refreshCount >= 1 && source.snapshotCount >= 3
        }
        sampler.stop()
        XCTAssertTrue(relance)
    }

    func testEntreeEnModeLegerOublieLaListeDeProcessus() async {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        _ = await attendre { source.refreshCount >= 1 }
        XCTAssertEqual(source.oubliCount, 0)
        sampler.modeLeger = true
        let oubliee = await attendre(delaiMax: 3) { source.oubliCount == 1 }
        sampler.stop()
        XCTAssertTrue(oubliee)
    }

    func testSortieDuModeLegerVideLHistorique() async {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.modeLeger = true
        sampler.start()
        _ = await attendre { !sampler.cpuHistory.isEmpty }
        sampler.modeLeger = false
        // Les points a 5 s ne se melangent pas a ceux a 1 s : l'historique
        // repart du tour qui suit la sortie.
        XCTAssertTrue(sampler.cpuHistory.isEmpty)
        sampler.stop()
    }

    func testSortiePendantUneCollecteNEnLancePasUneSeconde() async {
        let source = SourceLegere()
        source.durer(0.3)
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.modeLeger = true
        sampler.start()
        // Sortie en pleine collecte : l'ancienne boucle ne doit pas etre
        // doublee d'une nouvelle qui collecterait en parallele.
        _ = await attendre { source.snapshotCount >= 1 }
        sampler.modeLeger = false
        _ = await attendre(delaiMax: 3) { source.snapshotCount >= 4 }
        sampler.stop()
        XCTAssertEqual(source.simultaneesMax, 1)
    }

    func testApresTourRecoitLInstantaneOuNilEnEchec() async {
        let source = SourceLegere()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        var recus: [Bool] = []
        sampler.apresTour = { recus.append($0 != nil) }
        sampler.affichageSuspendu = true
        sampler.start()
        let succes = await attendre { recus.contains(true) }
        source.echouer(true)
        let echec = await attendre { recus.last == false }
        sampler.stop()
        // Suspension comprise : l'icone est nourrie fenetre cachee.
        XCTAssertTrue(succes)
        XCTAssertTrue(echec)
    }
}
