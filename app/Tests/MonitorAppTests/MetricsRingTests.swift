import XCTest
@testable import MonitorApp

final class MetricsRingTests: XCTestCase {

    func testRemplissageSimple() {
        var ring = MetricsRing<Double>(capacity: 3)
        ring.append(1); ring.append(2)
        XCTAssertEqual(ring.values, [1, 2])
        XCTAssertEqual(ring.count, 2)
    }

    // Le depassement est le cas normal, pas le cas limite : l'anneau tourne en
    // permanence des la sixieme minute.
    func testDebordementGardeLesPlusRecents() {
        var ring = MetricsRing<Double>(capacity: 3)
        for v in 1...5 { ring.append(Double(v)) }
        XCTAssertEqual(ring.values, [3, 4, 5])
        XCTAssertEqual(ring.count, 3)
    }

    func testAnneauVide() {
        let ring = MetricsRing<Double>(capacity: 3)
        XCTAssertTrue(ring.values.isEmpty)
        XCTAssertEqual(ring.count, 0)
    }

    // Une capacite nulle ou negative ne doit pas produire un anneau qui plante
    // a la premiere ecriture : elle est ramenee a 1.
    func testCapaciteDegenereeEstBornee() {
        var ring = MetricsRing<Double>(capacity: 0)
        ring.append(1); ring.append(2)
        XCTAssertEqual(ring.values, [2])
    }
}
