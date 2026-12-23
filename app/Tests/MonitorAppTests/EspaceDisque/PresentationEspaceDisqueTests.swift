import XCTest
@testable import MonitorApp

final class PresentationEspaceDisqueTests: XCTestCase {

    private let go: Int64 = 1_000_000_000
    private let maintenant = Date(timeIntervalSince1970: 1_000_000)

    private func emplacement(_ id: String, action: ActionNettoyage = .supprimerContenu,
                             risque: Risque = .sur, partiel: Bool = false,
                             explication: String = "Explication.") -> Emplacement {
        Emplacement(id: id, libelle: "Libelle \(id)", explication: explication,
                    racines: [URL(fileURLWithPath: "/tmp/\(id)")], exclusions: [],
                    action: action, risque: risque, aBlanc: nil, partiel: partiel, outilRequis: nil)
    }

    private func ligne(_ e: Emplacement, occupe: MesureOccupe?, recuperable: Int64? = nil,
                       enCours: Bool = false, message: String? = nil,
                       statut: StatutNettoyage? = nil) -> EspaceDisqueModele.Ligne {
        EspaceDisqueModele.Ligne(emplacement: e, occupe: occupe, recuperable: recuperable,
                                 actionEnCours: enCours, message: message, statut: statut)
    }

    private func presenter(_ lignes: [EspaceDisqueModele.Ligne],
                           volume: EspaceVolume? = EspaceVolume(libre: 200 * 1_000_000_000,
                                                                total: 500 * 1_000_000_000),
                           note: String? = nil, mesureLe: Date? = nil,
                           nettoyable: Set<String>? = nil) -> PresentationEspaceDisque {
        PresentationEspaceDisque(lignes: lignes, volume: volume, noteVolume: note, mesureLe: mesureLe,
                                 peutNettoyer: { id in nettoyable?.contains(id) ?? true },
                                 maintenant: maintenant)
    }

    // MARK: - Volume et age

    func testEnteteVolume() {
        let p = presenter([], note: "Une note")
        XCTAssertFalse(p.volume.inconnu)
        XCTAssertEqual(p.volume.libre, EspaceDisqueModele.formater(200 * go))
        XCTAssertEqual(p.volume.total, EspaceDisqueModele.formater(500 * go))
        XCTAssertEqual(p.volume.occupe, EspaceDisqueModele.formater(300 * go))
        XCTAssertEqual(p.volume.fraction ?? -1, 0.6, accuracy: 1e-9)
        XCTAssertEqual(p.volume.note, "Une note")
        XCTAssertFalse(p.volume.nom.isEmpty)
    }

    func testVolumeInconnu() {
        XCTAssertTrue(presenter([], volume: nil).volume.inconnu)
        XCTAssertNil(presenter([], volume: nil).volume.fraction)
        let zero = presenter([], volume: EspaceVolume(libre: 0, total: 0))
        XCTAssertTrue(zero.volume.inconnu)
        XCTAssertNil(zero.volume.fraction)
    }

    func testAgeMesure() {
        XCTAssertNil(presenter([]).ageMesure)
        XCTAssertEqual(presenter([], mesureLe: maintenant.addingTimeInterval(-42)).ageMesure,
                       "mesuré il y a 42 s")
        XCTAssertEqual(presenter([], mesureLe: maintenant.addingTimeInterval(-185)).ageMesure,
                       "mesuré il y a 3 min")
        XCTAssertEqual(presenter([], mesureLe: maintenant.addingTimeInterval(5)).ageMesure,
                       "mesuré il y a 0 s")
    }

    // MARK: - Recuperable

    func testRecuperableExactSommeContenuEtOutil() {
        let docker = emplacement("docker", action: .outil(.dockerPrune))
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(docker, occupe: .octets(20 * go), recuperable: 4 * go),
        ])
        XCTAssertEqual(p.recuperable, .exact(EspaceDisqueModele.formater(14 * go)))
    }

    func testRecuperableAuMoinsSiEntreePartielle() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("part", partiel: true), occupe: .octets(5 * go)),
        ])
        XCTAssertEqual(p.recuperable, .auMoins(EspaceDisqueModele.formater(10 * go)))
    }

    func testRecuperableAuMoinsSiOutilSansMesureABlanc() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("outil", action: .outil(.dockerPrune)), occupe: .octets(3 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
        ])
        XCTAssertEqual(p.recuperable, .auMoins(EspaceDisqueModele.formater(10 * go)))
    }

    func testRecuperableEnMesure() {
        let p = presenter([
            ligne(emplacement("cache"), occupe: .octets(10 * go)),
            ligne(emplacement("encore"), occupe: nil),
        ])
        XCTAssertEqual(p.recuperable, .enMesure)
    }

    func testRecuperableIgnoreMailEtAfficher() {
        let p = presenter([
            ligne(emplacement("mail", risque: .lectureSeule), occupe: .octets(30 * go)),
            ligne(emplacement("voir", action: .afficherDansFinder), occupe: nil),
            ligne(emplacement("cache"), occupe: .octets(2 * go)),
        ])
        XCTAssertEqual(p.recuperable, .exact(EspaceDisqueModele.formater(2 * go)))
    }

    func testRecuperableAucun() {
        XCTAssertEqual(presenter([]).recuperable, .aucun)
        XCTAssertEqual(presenter([
            ligne(emplacement("mail", risque: .lectureSeule), occupe: .octets(30 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
            ligne(emplacement("vide"), occupe: .absent),
        ]).recuperable, .aucun)
    }

    // MARK: - Lignes

    func testTextesDeTaille() {
        let p = presenter([
            ligne(emplacement("a"), occupe: nil),
            ligne(emplacement("b"), occupe: .octets(2 * go)),
            ligne(emplacement("c"), occupe: .absent),
            ligne(emplacement("d"), occupe: .accesRefuse),
            ligne(emplacement("e"), occupe: .illisible),
        ])
        XCTAssertEqual(p.lignes.map(\.taille), [
            .enMesure, .octets(EspaceDisqueModele.formater(2 * go)), .absent, .refuse, .illisible,
        ])
        XCTAssertEqual(p.lignes.map(\.id), ["a", "b", "c", "d", "e"])
    }

    func testTextesFixesDeTaille() {
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.absent.texte, "Plus rien à cet emplacement")
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.refuse.texte, "Accès refusé par macOS")
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.illisible.texte, "Taille inconnue")
        XCTAssertNil(PresentationEspaceDisque.TexteTaille.enMesure.texte)
        XCTAssertEqual(PresentationEspaceDisque.TexteTaille.octets("2 Go").texte, "2 Go")
    }

    func testRecuperablePartielEtRisque() {
        let p = presenter([
            ligne(emplacement("a", risque: .aVerifier, partiel: true),
                  occupe: .octets(2 * go), recuperable: go),
            ligne(emplacement("b", risque: .lectureSeule), occupe: .octets(go), recuperable: go / 2),
            ligne(emplacement("c"), occupe: .accesRefuse, recuperable: go),
            ligne(emplacement("d"), occupe: .octets(go)),
        ])
        XCTAssertEqual(p.lignes[0].recuperable, "récupérable : \(EspaceDisqueModele.formater(go))")
        XCTAssertEqual(p.lignes[0].montantRecuperable, EspaceDisqueModele.formater(go))
        XCTAssertTrue(p.lignes[0].partiel)
        XCTAssertEqual(p.lignes[0].risque, .aVerifier)
        XCTAssertEqual(p.lignes[1].risque, .lectureSeule)
        XCTAssertEqual(p.lignes[2].risque, .sur)
        // Pas de montant si l'occupe n'est pas mesure en octets.
        XCTAssertNil(p.lignes[2].recuperable)
        XCTAssertNil(p.lignes[2].montantRecuperable)
        XCTAssertNil(p.lignes[3].recuperable)
        XCTAssertFalse(p.lignes[3].partiel)
    }

    func testMessageEtStatutRepris() {
        let p = presenter([ligne(emplacement("a"), occupe: .octets(go), message: "ok",
                                 statut: .succesPartiel)])
        XCTAssertEqual(p.lignes[0].message, "ok")
        XCTAssertEqual(p.lignes[0].statut, .succesPartiel)
        XCTAssertEqual(p.lignes[0].libelle, "Libelle a")
        XCTAssertEqual(p.lignes[0].explication, "Explication.")
    }

    func testFractionBarre() {
        let p = presenter([
            ligne(emplacement("grand"), occupe: .octets(8 * go)),
            ligne(emplacement("moitie"), occupe: .octets(4 * go)),
            ligne(emplacement("refus"), occupe: .accesRefuse),
            ligne(emplacement("mesure"), occupe: nil),
            ligne(emplacement("absent"), occupe: .absent),
        ])
        XCTAssertEqual(p.lignes[0].fractionBarre, 1)
        XCTAssertEqual(p.lignes[1].fractionBarre ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertNil(p.lignes[2].fractionBarre)
        XCTAssertNil(p.lignes[3].fractionBarre)
        XCTAssertNil(p.lignes[4].fractionBarre)
    }

    func testFractionBarreNilSiToutEstVide() {
        let p = presenter([ligne(emplacement("a"), occupe: .octets(0))])
        XCTAssertNil(p.lignes[0].fractionBarre)
    }

    func testActionsDansLOrdreDePriorite() {
        let finder = emplacement("finder", action: .afficherDansFinder)
        let p = presenter([
            ligne(finder, occupe: .accesRefuse),
            ligne(emplacement("refus"), occupe: .accesRefuse, enCours: true),
            ligne(emplacement("absent"), occupe: .absent, enCours: true),
            ligne(emplacement("encours"), occupe: .octets(go), enCours: true),
            ligne(emplacement("actif"), occupe: .octets(go)),
            ligne(emplacement("inactif"), occupe: .octets(go)),
            ligne(emplacement("mesure"), occupe: nil),
        ], nettoyable: ["actif"])
        XCTAssertEqual(p.lignes.map(\.action), [
            .afficher, .reglages, .aucune, .enCours,
            .nettoyer(actif: true), .nettoyer(actif: false), .nettoyer(actif: false),
        ])
    }

    // MARK: - Confirmation

    func testMessageConfirmationSupprimerContenu() {
        let p = presenter([
            ligne(emplacement("a"), occupe: .octets(2 * go)),
            ligne(emplacement("b"), occupe: nil),
        ])
        XCTAssertEqual(p.lignes[0].messageConfirmation,
                       "Explication. Espace libéré : \(EspaceDisqueModele.formater(2 * go)).")
        XCTAssertEqual(p.lignes[1].messageConfirmation, "Explication.")
    }

    func testMessageConfirmationOutilRecuperable() {
        let outil = ActionNettoyage.outil(.dockerPrune)
        let p = presenter([
            ligne(emplacement("a", action: outil), occupe: .octets(go), recuperable: 4 * go),
            ligne(emplacement("b", action: outil, partiel: true), occupe: .octets(go), recuperable: 4 * go),
            ligne(emplacement("c", action: outil, partiel: true), occupe: .octets(go)),
            ligne(emplacement("d", action: outil), occupe: .octets(go)),
        ])
        let m = EspaceDisqueModele.formater(4 * go)
        XCTAssertEqual(p.lignes[0].messageConfirmation, "Explication. Récupérable : \(m).")
        XCTAssertEqual(p.lignes[1].messageConfirmation, "Explication. Récupérable : une partie de \(m).")
        XCTAssertEqual(p.lignes[2].messageConfirmation, "Explication. Une partie seulement sera récupérée.")
        XCTAssertEqual(p.lignes[3].messageConfirmation, "Explication.")
    }
}
