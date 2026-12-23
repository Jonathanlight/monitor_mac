import XCTest
@testable import MonitorApp
import MonitorCore

final class PresentationProcessusTests: XCTestCase {

    private func proc(_ pid: Int32, cpu: Double = 1, memMB: Int = 10, score: Double = 1,
                      protege: Bool = false, possede: Bool = true) -> ProcessSample {
        ProcessSample(pid: pid, name: "p\(pid)", cpu: cpu, memMB: memMB, score: score,
                      guilty: false, isProtected: protege, isOwned: possede)
    }

    private func snapshot(
        processus: [ProcessSample] = [],
        memoire: Bool = true,
        sampledAt: Date? = Date(),
        available: Bool = true,
        failed: Bool = false
    ) -> Snapshot {
        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: nil, load: nil,
            memory: memoire
                ? MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024, compressedMB: 512, percent: 50)
                : nil,
            swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil, powerSource: .secteur,
                                     battery: BatterySample(percent: nil, condition: nil, cycles: nil)),
            processes: processus, procsAvailable: available,
            procsSampledAt: sampledAt, procsFailed: failed,
            diagnostics: [], verdict: .sain)
    }

    private func presentation(_ s: Snapshot, tri: CleTri = .score, erreur: String? = nil,
                              maintenant: Date = Date()) -> PresentationSurveillance {
        PresentationSurveillance(snapshot: s, historiques: Historiques(), tri: tri,
                                 erreur: erreur, maintenant: maintenant)
    }

    func testDixPremiersSelonLeTri() {
        let ps = (1...12).map { proc(Int32($0), cpu: Double($0), memMB: $0 == 3 ? 5000 : $0, score: Double($0)) }
        let s = snapshot(processus: ps)
        XCTAssertEqual(presentation(s).processus.count, 10)
        XCTAssertEqual(presentation(s, tri: .memoire).processus.first?.id, 3)
        XCTAssertEqual(presentation(s, tri: .cpu).processus.first?.id, 12)
    }

    func testBarreMemoireSansTotal() {
        let s = snapshot(processus: [proc(1), proc(2)], memoire: false)
        XCTAssertTrue(presentation(s, tri: .memoire).processus.allSatisfy { $0.fractionBarre == nil })
    }

    func testBarreMemoireRapportee() {
        let s = snapshot(processus: [proc(1, memMB: 4096)])
        XCTAssertEqual(presentation(s, tri: .memoire).processus.first?.fractionBarre, 0.25)
    }

    func testBarreCPUBornee() {
        let l = presentation(snapshot(processus: [proc(1, cpu: 250)])).processus[0]
        XCTAssertEqual(l.fractionBarre, 1)
        XCTAssertEqual(l.cpu, "250.0 %")
        XCTAssertEqual(l.memoire, "10 Mo")
        XCTAssertEqual(l.score, "1.0")
        XCTAssertEqual(l.pid, "1")
    }

    func testArretable() {
        let s = snapshot(processus: [proc(1, protege: true), proc(2, possede: false), proc(3)])
        let l = Dictionary(uniqueKeysWithValues: presentation(s).processus.map { ($0.id, $0.arretable) })
        XCTAssertEqual(l[1], false)
        XCTAssertEqual(l[2], false)
        XCTAssertEqual(l[3], true)
    }

    func testAgeQuatreEtats() {
        let maintenant = Date()
        let il = maintenant.addingTimeInterval(-4)
        let ps = [proc(1), proc(2)]
        XCTAssertEqual(presentation(snapshot(sampledAt: nil), maintenant: maintenant).ageListe,
                       "Première mesure de la liste en cours…")
        XCTAssertNil(presentation(snapshot(sampledAt: nil, failed: true), maintenant: maintenant).ageListe)
        XCTAssertEqual(presentation(snapshot(processus: ps, sampledAt: il), maintenant: maintenant).ageListe,
                       "2 processus · mesurés il y a 4 s")
        XCTAssertEqual(
            presentation(snapshot(processus: ps, sampledAt: il, available: false, failed: true),
                         maintenant: maintenant).ageListe,
            "2 processus · dernière mesure valable il y a 4 s")
    }

    /// Seul l'amorcage (jamais mesuree, sans echec) promet une liste a venir :
    /// un `ps` mort depuis le lancement n'a pas de squelette a montrer.
    func testListeEnAmorcage() {
        XCTAssertTrue(presentation(snapshot(sampledAt: nil)).listeEnAmorcage)
        XCTAssertFalse(presentation(snapshot(sampledAt: nil, failed: true)).listeEnAmorcage)
        XCTAssertFalse(presentation(snapshot(sampledAt: Date())).listeEnAmorcage)
        XCTAssertFalse(presentation(snapshot(sampledAt: Date(), available: false, failed: true))
                       .listeEnAmorcage)
    }

    func testBandeauPs() {
        XCTAssertNil(presentation(snapshot()).bandeauPs)
        XCTAssertEqual(presentation(snapshot(sampledAt: nil, failed: true)).bandeauPs,
                       "Liste des processus illisible (ps n'a pas répondu) — "
                       + "aucune mesure valable depuis le lancement.")
        XCTAssertEqual(presentation(snapshot(failed: true)).bandeauPs,
                       "Liste des processus illisible (ps n'a pas répondu) — "
                       + "affichage figé sur la dernière mesure.")
    }

    func testBandeauErreur() {
        XCTAssertEqual(presentation(snapshot(), erreur: "Boom").bandeauErreur,
                       "Dernière mesure en échec : Boom")
        XCTAssertNil(presentation(snapshot()).bandeauErreur)
    }

    func testChampsDeBase() {
        let p = presentation(snapshot())
        XCTAssertEqual(p.jauges.count, 5)
        XCTAssertEqual(p.noteSwap, ConstructionPresentation.noteSwap)
        XCTAssertEqual(p.verdict, .sain)
    }
}
