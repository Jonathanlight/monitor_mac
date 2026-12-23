import XCTest
@testable import MonitorCore

final class LangueTests: XCTestCase {

    override func tearDown() {
        Langue.courante = .francais
        super.tearDown()
    }

    func testSousXCTestLaLangueDeDepartEstLeFrancais() {
        XCTAssertEqual(Langue.courante, .francais)
    }

    func testUnReglageExpliciteLEmporteSurLeSysteme() {
        XCTAssertEqual(Langue.resolue(reglage: "en", preferees: ["fr-FR"]), .anglais)
        XCTAssertEqual(Langue.resolue(reglage: "fr", preferees: ["en-US"]), .francais)
    }

    func testSansReglageLaLangueSuitLeSysteme() {
        XCTAssertEqual(Langue.resolue(reglage: nil, preferees: ["fr-CA", "en-US"]), .francais)
        XCTAssertEqual(Langue.resolue(reglage: nil, preferees: ["en-GB"]), .anglais)
        // Ni francais ni anglais : anglais.
        XCTAssertEqual(Langue.resolue(reglage: nil, preferees: ["de-DE", "fr-FR"]), .anglais)
        XCTAssertEqual(Langue.resolue(reglage: nil, preferees: []), .anglais)
    }

    func testUnReglageInconnuSuitLeSysteme() {
        XCTAssertEqual(Langue.resolue(reglage: "es", preferees: ["fr-FR"]), .francais)
    }

    func testTrRendLeTexteDeLaLangueEnVigueur() {
        XCTAssertEqual(tr("Nettoyer", "Clean"), "Nettoyer")
        Langue.courante = .anglais
        XCTAssertEqual(tr("Nettoyer", "Clean"), "Clean")
    }

    func testAppliquerPoseLaLangue() {
        XCTAssertEqual(Langue.appliquer(reglage: "en"), .anglais)
        XCTAssertEqual(Langue.courante, .anglais)
    }

    func testSeparateurDecimalDeLaLangue() {
        XCTAssertEqual(Langue.francais.decimal("81.72 GB"), "81,72 GB")
        XCTAssertEqual(Langue.anglais.decimal("81,72 GB"), "81.72 GB")
    }

    func testTailleEnOctetsSelonLaLangue() {
        let francais = texteOctets(81_720_000_000)
        Langue.courante = .anglais
        let anglais = texteOctets(81_720_000_000)
        XCTAssertFalse(francais.contains("."), francais)
        XCTAssertFalse(anglais.contains(","), anglais)
        XCTAssertEqual(francais.replacingOccurrences(of: ",", with: "."), anglais)
    }
}
