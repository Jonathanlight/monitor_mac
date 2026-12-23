import XCTest
@testable import MonitorApp

final class GeometrieCourbeTests: XCTestCase {
    func testSegmentsCoupesParLesTrous() {
        let s = GeometrieCourbe.segments(valeurs: [10, 20, nil, 30, 40], maximum: 100,
                                         largeur: 400, hauteur: 100)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[0].count, 2)
        XCTAssertEqual(s[1].count, 2)
        XCTAssertEqual(s[0][0], CGPoint(x: 0, y: 90))
    }

    func testValeurAuDelaPlafonnee() {
        let s = GeometrieCourbe.segments(valeurs: [150, 50], maximum: 100, largeur: 100, hauteur: 100)
        XCTAssertEqual(s[0][0].y, 0)
    }

    func testMaximumNulOuUneValeur() {
        XCTAssertEqual(GeometrieCourbe.segments(valeurs: [1, 2], maximum: 0, largeur: 10, hauteur: 10), [])
        XCTAssertEqual(GeometrieCourbe.segments(valeurs: [1], maximum: 100, largeur: 10, hauteur: 10), [])
    }
}
