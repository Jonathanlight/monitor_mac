import XCTest
@testable import MonitorCore

final class SystemMetricsTests: XCTestCase {

    // Le calcul du pourcentage se teste sur des compteurs fabriques : c'est une
    // fonction pure, elle n'a pas besoin de la machine.
    func testDifferenceDeTicks() throws {
        let avant = CPUTicks(user: 100, system: 100, idle: 800, nice: 0)
        let apres = CPUTicks(user: 150, system: 250, idle: 1600, nice: 0)
        // deltas : user 50, system 150, idle 800 -> total 1000
        let s = try XCTUnwrap(SystemMetrics.cpuSample(from: avant, to: apres))
        XCTAssertEqual(s.user, 5.0, accuracy: 0.01)
        XCTAssertEqual(s.system, 15.0, accuracy: 0.01)
        XCTAssertEqual(s.idle, 80.0, accuracy: 0.01)
        XCTAssertEqual(s.busy, 20.0, accuracy: 0.01)
    }

    // Deux releves identiques : aucun temps ne s'est ecoule. Il n'y a alors
    // aucune periode a repartir — ni NaN (qui contaminerait tout le document
    // jusqu'a l'encodage JSON), ni zero (qui se lirait comme un processeur au
    // repos, revue finale I4), mais une absence de mesure.
    func testDifferenceNulleNeProduitPasDeMesure() {
        let t = CPUTicks(user: 10, system: 10, idle: 10, nice: 0)
        XCTAssertNil(SystemMetrics.cpuSample(from: t, to: t))
    }

    // Un compteur qui recule ne devrait pas arriver, mais un entier non signe
    // qui deborde produirait un delta negatif et un pourcentage absurde.
    func testCompteurQuiReculeEstNeutralise() {
        let avant = CPUTicks(user: 500, system: 500, idle: 500, nice: 0)
        let apres = CPUTicks(user: 100, system: 100, idle: 100, nice: 0)
        // Les trois deltas sont bornes a zero, donc le total aussi : rien a
        // mesurer, et surtout pas un processeur inoccupe.
        XCTAssertNil(SystemMetrics.cpuSample(from: avant, to: apres))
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
    //
    // `cpuSample` rend nil quand aucun tick n'a avance entre les deux releves
    // (total == 0, voir sa documentation) : sur une machine bridee ou peu
    // active, une fenetre fixe de 0.2 s peut ne rien voir bouger sans qu'aucun
    // code ne soit en cause — meme motif que la revue de fiabilite des tests
    // du 2026-08-18 (SamplerTests, ConcordanceTests). On sonde jusqu'a une
    // echeance bornee, en allongeant la fenetre a chaque tentative plutot que
    // de la repeter identique, et on echoue franchement si aucun tick n'a
    // jamais ete mesure.
    func testLectureReelleDuCPU() throws {
        let m = SystemMetrics()
        let a = try XCTUnwrap(m.cpuTicks())

        var sample: CPUSample?
        var attente: TimeInterval = 0.2
        let echeance = Date().addingTimeInterval(5)
        while sample == nil && Date() < echeance {
            Thread.sleep(forTimeInterval: attente)
            if let b = m.cpuTicks() {
                sample = SystemMetrics.cpuSample(from: a, to: b)
            }
            attente = min(attente * 2, 1.0)
        }

        let s = try XCTUnwrap(sample, "aucun tick CPU mesure apres plusieurs tentatives")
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

    func testLectureReelleDeLaCharge() throws {
        let ncpu = ProcessInfo.processInfo.activeProcessorCount
        let l = try XCTUnwrap(SystemMetrics().load(ncpu: ncpu))
        XCTAssertGreaterThanOrEqual(l.m1, 0)
        XCTAssertGreaterThanOrEqual(l.percent, 0)
    }

    // MARK: Cas extremes (ronde de correction 1)

    // Deux releves identiques au maximum representable : meme raisonnement que
    // testDifferenceNulleNeProduitPasNaN, mais a la borne haute du type pour
    // s'assurer qu'aucune soustraction n'y deborde avant le guard total > 0.
    func testDeuxRelevesIdentiquesAUInt64MaxNeProduisentPasNaN() {
        let t = CPUTicks(user: .max, system: .max, idle: .max, nice: .max)
        XCTAssertNil(SystemMetrics.cpuSample(from: t, to: t))
    }

    // Un compteur pres du maximum qui "recule" (debordement simule) doit voir
    // son delta borne a zero, sans faire basculer le total ni le busy hors
    // bornes — meme quand d'autres compteurs, eux, avancent normalement.
    func testCompteurQuiADebordeEtReculeEstBorneAZero() throws {
        let avant = CPUTicks(user: .max - 100, system: 1000, idle: 1000, nice: 0)
        let apres = CPUTicks(user: 50, system: 2000, idle: 1500, nice: 0)
        let s = try XCTUnwrap(SystemMetrics.cpuSample(from: avant, to: apres))
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertTrue(s.busy >= 0 && s.busy <= 100, "busy hors bornes : \(s.busy)")
    }

    // Des deltas de l'ordre de UInt64.max (pas un debordement, une vraie
    // difference enorme) doivent rester coherents une fois convertis en
    // pourcentages : la somme des trois composantes vaut toujours 100.
    func testDeltasPresDuMaximumRestentCoherents() throws {
        let avant = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let apres = CPUTicks(user: UInt64.max / 4, system: UInt64.max / 4,
                             idle: UInt64.max / 2, nice: 0)
        let s = try XCTUnwrap(SystemMetrics.cpuSample(from: avant, to: apres))
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertEqual(s.user + s.system + s.idle, 100, accuracy: 0.5)
    }

    // Un seul compteur qui bouge, tout pres du maximum, sur un fond fige :
    // busy doit plafonner exactement a 100, jamais le depasser.
    func testUnSeulCompteurBougeProcheDuMaximumBusyEstBorneA100() throws {
        let avant = CPUTicks(user: .max - 1000, system: 500, idle: 500, nice: 0)
        let apres = CPUTicks(user: .max, system: 500, idle: 500, nice: 0)
        let s = try XCTUnwrap(SystemMetrics.cpuSample(from: avant, to: apres))
        XCTAssertFalse(s.busy.isNaN)
        XCTAssertLessThanOrEqual(s.busy, 100)
        XCTAssertEqual(s.busy, 100, accuracy: 0.01)
    }

    // Pas de test pour la branche `nil` de load(ncpu:) : elle depend de
    // l'echec de getloadavg(3), un appel systeme qui n'echoue pas de maniere
    // provoquable depuis l'API publique de SystemMetrics (pas de point
    // d'injection sans changer sa signature). Un test qui appellerait
    // load(ncpu:) normalement n'exercerait que le chemin de succes deja
    // couvert par testLectureReelleDeLaCharge — je ne l'ajoute pas plutot que
    // d'ecrire un test qui ne teste rien.
}
