import XCTest
@testable import MonitorApp

final class ReglagesApparenceTests: XCTestCase {
    private let suite = "ReglagesApparenceTests"
    private var d: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        d = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        d.removePersistentDomain(forName: suite)
        d = nil
        super.tearDown()
    }

    func testVideDonneLesDefauts() {
        XCTAssertEqual(
            ReglagesApparence(lire: d),
            ReglagesApparence(theme: .cartesSombres, accent: .indigo, apparence: .auto, couleur: .vert))
    }

    func testLitLesValeursEnregistrees() {
        d.set("consoleNeon", forKey: "theme")
        d.set("ambre", forKey: "variante.consoleNeon")
        let r = ReglagesApparence(lire: d)
        XCTAssertEqual(r.theme, .consoleNeon)
        XCTAssertEqual(r.couleur, .ambre)
    }

    func testLitLesVariantesDesCartesEtDuClair() {
        d.set("cartesSombres", forKey: "theme")
        d.set("violet", forKey: "variante.cartesSombres")
        d.set("sombre", forKey: "variante.clairEpure")
        let r = ReglagesApparence(lire: d)
        XCTAssertEqual(r.theme, .cartesSombres)
        XCTAssertEqual(r.accent, .violet)
        XCTAssertEqual(r.apparence, .sombre)
    }

    func testValeurInconnueRetombeSurLeDefaut() {
        d.set("rose", forKey: "theme")
        d.set(42, forKey: "variante.cartesSombres")
        let r = ReglagesApparence(lire: d)
        XCTAssertEqual(r.theme, .cartesSombres)
        XCTAssertEqual(r.accent, .indigo)
    }

    func testValeursBrutesMemesReglesQueLaLecture() {
        XCTAssertEqual(
            ReglagesApparence(theme: nil, accent: nil, apparence: nil, couleur: nil),
            ReglagesApparence(theme: .cartesSombres, accent: .indigo, apparence: .auto, couleur: .vert))
        XCTAssertEqual(
            ReglagesApparence(theme: "cartesSombres", accent: "cyan", apparence: "rose", couleur: "bleu"),
            ReglagesApparence(theme: .cartesSombres, accent: .cyan, apparence: .auto, couleur: .bleu))
    }
}
