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

    // Le champ JSON de system_profiler ("Check Battery") et le vocabulaire du
    // mode texte ("Service Recommended", etc.) ne sont pas garantis
    // identiques d'une machine ou d'une version de macOS a l'autre (verifie
    // en direct a la tache 3, etape 5, ou les deux modes divergeaient sur
    // cette meme machine). La liste doit donc couvrir les deux vocabulaires
    // connus, pas seulement celui observe ici.
    func testCauseAvecChaqueLibelleDegrade() {
        let libellesDegrades = ["Service Recommended", "Replace Soon", "Replace Now",
                                "Check Battery", "Service Battery"]
        for libelle in libellesDegrades {
            XCTAssertEqual(PowerMetrics.cause(speedLimit: 20, thermalPressure: false,
                                              source: .secteur, condition: libelle, percent: 100),
                           .alimentation, "libelle non reconnu comme degrade : \(libelle)")
        }
    }

    func testCauseBornes() {
        // Le seuil teste percent < 20 : exactement 20 ne doit pas declencher
        // .alimentation par ce chemin.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: false,
                                          source: .secteur, condition: nil, percent: 20),
                       .inconnue)

        // La garde teste speedLimit < 100 : 99 doit entrer dans le corps de
        // la fonction (pas de court-circuit a .aucun), meme avec une
        // batterie par ailleurs saine et chargee.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 99, thermalPressure: false,
                                          source: .secteur, condition: "Normal", percent: 80),
                       .inconnue)

        // Ni condition ni pourcentage lisibles (capteurs absents), mais un
        // CPU bride : l'absence de donnee de batterie ne doit jamais se
        // traduire par une fausse .alimentation, seulement par .inconnue.
        XCTAssertEqual(PowerMetrics.cause(speedLimit: 50, thermalPressure: false,
                                          source: .secteur, condition: nil, percent: nil),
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
