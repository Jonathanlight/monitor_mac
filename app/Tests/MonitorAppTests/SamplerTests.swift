import XCTest
@testable import MonitorApp
@testable import MonitorCore

/// Source de test : rend ce qu'on lui dit, compte ce qu'on lui demande.
final class FakeSource: MetricsSource, @unchecked Sendable {
    var refreshCount = 0
    var totalCount = 0
    var erreurALaProchaine = false

    struct Boom: Error {}

    func snapshot(refreshingProcesses: Bool) throws -> Snapshot {
        totalCount += 1
        if refreshingProcesses { refreshCount += 1 }
        if erreurALaProchaine {
            erreurALaProchaine = false
            throw Boom()
        }
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 42, user: 30, system: 12, idle: 58),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024,
                                 compressedMB: 512, percent: 50),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [Diagnostic(code: "all_clear", severity: 0, message: "ok")],
            verdict: .sain)
    }
}

@MainActor
final class SamplerTests: XCTestCase {

    // La regle de la spec 16.3 : jamais plus d'un quart du temps passe dans ps,
    // jamais moins de 2 s entre deux listes, jamais plus de 15 s.
    func testCadenceDesProcessusSAutoLimite() {
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 0.25), 2.0, accuracy: 0.001,
                       "machine saine : le plancher de 2 s s'applique")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 1.3), 5.2, accuracy: 0.001,
                       "machine bridee : quatre fois le cout mesure")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 10), 15.0, accuracy: 0.001,
                       "machine tres lente : le plafond evite que la liste derive")
    }

    func testLEtatEstPublieApresLePremierEchantillon() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertNotNil(sampler.latest)
        XCTAssertEqual(sampler.latest?.cpu.busy, 42)
        XCTAssertGreaterThan(source.totalCount, 0)
    }

    // Les sparklines se nourrissent des jauges, une valeur par tour.
    func testLHistoriqueSeRemplit() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(300))
        sampler.stop()

        XCTAssertGreaterThan(sampler.cpuHistory.count, 1)
        XCTAssertEqual(sampler.cpuHistory.last, 42)
        XCTAssertEqual(sampler.memHistory.last, 50)
    }

    // Un echantillon en echec ne casse pas la boucle et n'efface rien : une
    // fenetre vide serait indiscernable d'une machine eteinte.
    func testUneErreurNEffacePasLEtat() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(150))
        source.erreurALaProchaine = true

        // Attente active plutot que delai fixe : a cette cadence (50 ms),
        // lastError redevient nil des le tour suivant celui en echec (dernier
        // etat, par conception). Un delai fixe, meme allonge, observe alors
        // presque toujours un etat deja reefface par un succes ulterieur —
        // ce n'est pas une instabilite que resout un delai plus long, il faut
        // observer l'etat au plus tot apres l'echec. Le sondage est borne
        // (2 s) pour echouer franchement si l'erreur n'est jamais signalee.
        var erreurVue = false
        for _ in 0..<400 {
            if sampler.lastError != nil { erreurVue = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        sampler.stop()

        XCTAssertTrue(erreurVue, "l'erreur n'est pas signalee")
        XCTAssertNotNil(sampler.latest, "l'etat precedent a ete efface par une erreur")
    }

    func testStopArreteLesHorloges() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(200))
        sampler.stop()
        let apresArret = source.totalCount
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(source.totalCount, apresArret,
                       "les horloges tournent encore apres stop()")
    }
}
