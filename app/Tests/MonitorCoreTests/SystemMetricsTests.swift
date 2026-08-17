import XCTest
@testable import MonitorCore

final class SystemMetricsTests: XCTestCase {

    // Le calcul du pourcentage se teste sur des compteurs fabriques : c'est une
    // fonction pure, elle n'a pas besoin de la machine.
    func testDifferenceDeTicks() {
        let avant = CPUTicks(user: 100, system: 100, idle: 800, nice: 0)
        let apres = CPUTicks(user: 150, system: 250, idle: 1600, nice: 0)
        // deltas : user 50, system 150, idle 800 -> total 1000
        let s = SystemMetrics.cpuSample(from: avant, to: apres)
        XCTAssertEqual(s.user, 5.0, accuracy: 0.01)
        XCTAssertEqual(s.system, 15.0, accuracy: 0.01)
        XCTAssertEqual(s.idle, 80.0, accuracy: 0.01)
        XCTAssertEqual(s.busy, 20.0, accuracy: 0.01)
    }

    // Deux relevés identiques : aucun temps ne s'est ecoule. Diviser par zero
    // donnerait NaN, qui contamine tout le document jusqu'a l'encodage JSON.
    func testDifferenceNulleNeProduitPasNaN() {
        let t = CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        let s = SystemMetrics.cpuSample(from: t, to: t)
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertEqual(s.busy, 0)
    }

    // Un compteur qui recule ne devrait pas arriver, mais un entier non signe
    // qui deborde produirait un delta negatif et un pourcentage absurde.
    func testCompteurQuiReculeEstNeutralise() {
        let avant = CPUTicks(user: 500, system: 500, idle: 500, nice: 0)
        let apres = CPUTicks(user: 100, system: 100, idle: 100, nice: 0)
        let s = SystemMetrics.cpuSample(from: avant, to: apres)
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertTrue(s.busy >= 0 && s.busy <= 100)
    }

    func testTendanceDeCharge() {
        XCTAssertEqual(SystemMetrics.trend(m1: 100, m15: 50), .enHausse)
        XCTAssertEqual(SystemMetrics.trend(m1: 50, m15: 100), .enBaisse)
        XCTAssertEqual(SystemMetrics.trend(m1: 100, m15: 100), .stable)
        // Le seuil de 15% evite de qualifier de hausse le bruit d'une machine calme.
        XCTAssertEqual(SystemMetrics.trend(m1: 105, m15: 100), .stable)
        XCTAssertEqual(SystemMetrics.trend(m1: 0, m15: 0), .stable)
    }

    // Tests d'integration : on ne verifie pas une valeur, mais qu'elle est
    // plausible. Le noyau est la source, on ne peut que constater sa coherence.
    func testLectureReelleDuCPU() throws {
        let m = SystemMetrics()
        let a = try XCTUnwrap(m.cpuTicks())
        Thread.sleep(forTimeInterval: 0.2)
        let b = try XCTUnwrap(m.cpuTicks())
        let s = SystemMetrics.cpuSample(from: a, to: b)
        XCTAssertTrue(s.busy >= 0 && s.busy <= 100, "busy hors bornes : \(s.busy)")
        XCTAssertEqual(s.user + s.system + s.idle, 100, accuracy: 1.0)
    }

    func testLectureReelleDeLaMemoire() throws {
        let m = try XCTUnwrap(SystemMetrics().memory())
        XCTAssertGreaterThan(m.totalMB, 512)
        XCTAssertGreaterThan(m.usedMB, 0)
        XCTAssertLessThanOrEqual(m.usedMB, m.totalMB)
        XCTAssertTrue(m.percent >= 0 && m.percent <= 100)
    }

    func testLectureReelleDeLaCharge() {
        let ncpu = ProcessInfo.processInfo.activeProcessorCount
        let l = SystemMetrics().load(ncpu: ncpu)
        XCTAssertGreaterThanOrEqual(l.m1, 0)
        XCTAssertGreaterThanOrEqual(l.percent, 0)
    }
}
