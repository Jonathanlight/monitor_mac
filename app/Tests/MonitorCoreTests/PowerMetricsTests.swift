import XCTest
@testable import MonitorCore

final class PowerMetricsTests: XCTestCase {

    func testNiveauSelonLeBridage() {
        XCTAssertEqual(PowerMetrics.level(speedLimit: 100), .normal)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 90), .modere)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 70), .eleve)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 40), .critique)
        XCTAssertEqual(PowerMetrics.level(speedLimit: 20), .critique)
    }

    // C'est la regle qui a demande le plus d'iterations dans le script : un
    // CPU bride n'est pas forcement un CPU chaud, et confondre les deux envoie
    // nettoyer des ventilateurs qui n'y sont pour rien.
    func testCauseDuBridage() {
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 100, thermalPressure: false,
                                          source: .secteur, condition: nil, percent: 80),
                       .aucun)

        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: true,
                                          source: .secteur, condition: nil, percent: 80),
                       .chaleur)

        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .batterie, condition: nil, percent: 30),
                       .alimentation)

        // Sur secteur, sans alerte thermique, mais batterie declaree hors service :
        // brancher le chargeur ne suffit pas, la batterie limite toujours.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .secteur,
                                          condition: "Service Recommended", percent: 100),
                       .alimentation)

        // Sur secteur, batterie tres basse : encore l'alimentation.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                          source: .secteur, condition: "Normal", percent: 10),
                       .alimentation)

        // Sur secteur, batterie saine et chargee, pas d'alerte thermique :
        // on ne sait pas, et on le dit.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: false,
                                          source: .secteur, condition: "Normal", percent: 90),
                       .inconnue)
    }

    // Integration : on verifie la plausibilite, pas une valeur.
    func testLectureReelleDuBridage() throws {
        let sl = try XCTUnwrap(PowerMetrics().speedLimit(),
                               "IOPMCopyCPUPowerStatus indisponible")
        XCTAssertTrue(sl > 0 && sl <= 100, "speedLimit hors bornes : \(sl)")
    }

    func testLectureReelleDeLaSource() {
        let s = PowerMetrics().powerSource()
        XCTAssertNotEqual(s, .inconnue, "source d'alimentation illisible")
    }

    func testLectureReelleDeLaBatterie() throws {
        let p = PowerMetrics().batteryPercent()
        if let p { XCTAssertTrue(p >= 0 && p <= 100) }
        // Machine de bureau sans batterie : nil est une reponse valide.
    }
}
