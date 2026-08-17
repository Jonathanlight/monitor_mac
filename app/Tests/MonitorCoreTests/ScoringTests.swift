import XCTest
@testable import MonitorCore

final class ScoringTests: XCTestCase {

    func testCalculDuScore() {
        // CPU% + 10 par Go resident
        XCTAssertEqual(Scoring.score(cpu: 40, memMB: 1024), 50, accuracy: 0.01)
        XCTAssertEqual(Scoring.score(cpu: 0, memMB: 0), 0, accuracy: 0.01)
    }

    func testDetectionDesCoupables() {
        XCTAssertTrue(Scoring.isGuilty(score: 60, cpu: 10, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 55, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 10, memMB: 3000))
        XCTAssertFalse(Scoring.isGuilty(score: 10, cpu: 10, memMB: 100))
    }

    // Arreter WindowServer deconnecte la session graphique ; kill -9 sur
    // launchd fait paniquer le noyau. Ce refus n'est pas negociable.
    func testProcessusProteges() {
        XCTAssertTrue(Scoring.isProtected(name: "WindowServer", pid: 235))
        XCTAssertTrue(Scoring.isProtected(name: "kernel_task", pid: 0))
        XCTAssertTrue(Scoring.isProtected(name: "launchd", pid: 1))
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 1),
                      "le PID 1 est protege quel que soit son nom")
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 0))
        XCTAssertFalse(Scoring.isProtected(name: "Spotify", pid: 532))
    }

    func testMachineSaine() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: "Normal", cycles: 100)),
            guiltyCount: 0)
        XCTAssertEqual(verdict, .sain)
        XCTAssertEqual(diags.map(\.code), ["all_clear"])
    }

    // Le cas de la nuit du 17 aout : bride par l'alimentation, pas par la
    // chaleur, sur une machine dont la batterie est declaree hors service.
    func testBridageParAlimentation() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 94, user: 17, system: 77, idle: 6),
            load: LoadSample(m1: 136, m5: 100, m15: 80, percent: 850, trend: .enHausse),
            memory: MemorySample(usedMB: 22528, totalMB: 32768, wiredMB: 3400,
                                 compressedMB: 1800, percent: 68),
            swap: SwapSample(usedMB: 708, totalMB: 2048, percent: 34),
            throttle: ThrottleSample(speedLimit: 20, level: .critique,
                                     cause: .alimentation, powerSource: .batterie,
                                     battery: BatterySample(percent: 26,
                                                            condition: "Service Recommended",
                                                            cycles: 1577)),
            guiltyCount: 2)
        XCTAssertEqual(verdict, .surcharge)
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("throttle"))
        XCTAssertTrue(codes.contains("throttle_cause_power"))
        XCTAssertTrue(codes.contains("battery_service"))
        XCTAssertTrue(codes.contains("sys_dominant"),
                      "temps noyau 77% contre 17% utilisateur")
        XCTAssertTrue(codes.contains("load_saturated"))
        XCTAssertTrue(codes.contains("guilty_procs"))
        XCTAssertFalse(codes.contains("throttle_cause_heat"),
                       "aucune alerte thermique : la chaleur n'est pas la cause")
    }

    // Un verdict non vert doit toujours etre explique. C'est le defaut qui a
    // ete corrige dans le script : un palier montait la severite sans produire
    // le moindre diagnostic, et l'interface affichait un etat inexplique.
    func testTouteSeveriteEstExpliquee() {
        let cas: [(String, MemorySample)] = [
            ("mem 85%", MemorySample(usedMB: 27852, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 85)),
            ("mem 95%", MemorySample(usedMB: 31129, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 95)),
        ]
        for (label, mem) in cas {
            let (diags, verdict) = Scoring.analyze(
                cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
                load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
                memory: mem,
                swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                         powerSource: .secteur,
                                         battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
                guiltyCount: 0)
            if verdict != .sain {
                XCTAssertFalse(diags.isEmpty,
                               "\(label) : verdict \(verdict.rawValue) sans aucun diagnostic")
            }
        }
    }

    func testSeveriteMaximaleDonneLeVerdict() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 2000, totalMB: 2048, percent: 97),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            guiltyCount: 0)
        XCTAssertEqual(verdict.level, diags.map(\.severity).max() ?? 0)
    }
}
