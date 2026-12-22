import Darwin
import XCTest
@testable import MonitorApp
@testable import MonitorCore

final class ArretApplicationTests: XCTestCase {

    /// Table de processus factice : aucun vrai processus n'est liste, sonde
    /// ni signale. Verrou parce que toutes les fermetures sont `@Sendable`.
    final class Systeme: @unchecked Sendable {
        struct Proc { let pid: Int32; let chemin: String; var possede = true }

        private let verrou = NSLock()
        private var _procs: [Proc]
        /// PID qui partent d'eux-memes a la demande de fermeture.
        private let partentALaFermeture: Set<Int32>
        /// PID qui obeissent a SIGTERM ; les autres l'ignorent.
        private let obeissentASigterm: Set<Int32>
        /// PID qui survivent meme a SIGKILL (zombie, par exemple).
        private let immortels: Set<Int32>
        private(set) var _fermetures: [Int32] = []
        private(set) var _signaux: [(pid: Int32, sig: Int32)] = []
        private(set) var _echantillons: [Int32] = []

        init(_ procs: [Proc], partentALaFermeture: Set<Int32> = [],
             obeissentASigterm: Set<Int32> = [], immortels: Set<Int32> = []) {
            _procs = procs
            self.partentALaFermeture = partentALaFermeture
            self.obeissentASigterm = obeissentASigterm
            self.immortels = immortels
        }

        private func avecVerrou<T>(_ f: () -> T) -> T {
            verrou.lock(); defer { verrou.unlock() }; return f()
        }

        var fermetures: [Int32] { avecVerrou { _fermetures } }
        var signaux: [(pid: Int32, sig: Int32)] { avecVerrou { _signaux } }
        var echantillons: [Int32] { avecVerrou { _echantillons } }

        func lister() -> [(pid: Int32, chemin: String)] {
            avecVerrou { _procs.map { (pid: $0.pid, chemin: $0.chemin) } }
        }
        func fermer(_ pid: Int32) {
            avecVerrou {
                _fermetures.append(pid)
                if partentALaFermeture.contains(pid) { _procs.removeAll { $0.pid == pid } }
            }
        }
        /// Chemin relu juste avant l'arret ; un remplacement simule un `exec`
        /// hors du paquet ou un PID reattribue.
        private var _cheminsRelus: [Int32: String] = [:]
        /// Nom rendu par `ps` a la place du vrai, pour simuler un PID recycle.
        private var _nomsEchantillon: [Int32: String] = [:]
        func relirePlutot(_ pid: Int32, _ chemin: String) { avecVerrou { _cheminsRelus[pid] = chemin } }
        func echantillonNomme(_ pid: Int32, _ nom: String) { avecVerrou { _nomsEchantillon[pid] = nom } }
        func chemin(_ pid: Int32) -> String? {
            avecVerrou { _cheminsRelus[pid] ?? _procs.first { $0.pid == pid }?.chemin }
        }
        func retirer(_ pid: Int32) { avecVerrou { _procs.removeAll { $0.pid == pid } } }
        func nom(_ pid: Int32) -> String? {
            avecVerrou {
                _procs.first { $0.pid == pid }.map { ProcessSampler.normalizedName(from: $0.chemin) }
            }
        }
        func vivant(_ pid: Int32) -> Bool { avecVerrou { _procs.contains { $0.pid == pid } } }
        func envoyer(_ pid: Int32, _ sig: Int32) -> KillAction.EnvoiSignal {
            avecVerrou {
                _signaux.append((pid, sig))
                guard _procs.contains(where: { $0.pid == pid }) else { return .cibleAbsente }
                let part = sig == SIGKILL ? !immortels.contains(pid) : obeissentASigterm.contains(pid)
                if part { _procs.removeAll { $0.pid == pid } }
                return .envoye
            }
        }
        func echantillon(_ pid: Int32) -> ProcessSample? {
            avecVerrou {
                _echantillons.append(pid)
                return _procs.first { $0.pid == pid }.map {
                    ProcessSample(pid: $0.pid,
                                  name: _nomsEchantillon[$0.pid] ?? ProcessSampler.normalizedName(from: $0.chemin),
                                  cpu: 0, memMB: 10, score: 0, guilty: false,
                                  isProtected: false, isOwned: $0.possede)
                }
            }
        }
    }

    /// Horloge et pause factices : la pause avance l'horloge, rien ne dort.
    final class Temps: @unchecked Sendable {
        private let verrou = NSLock()
        private var maintenant = Date(timeIntervalSince1970: 1_000_000)
        private var _pauses: [TimeInterval] = []
        var pauses: [TimeInterval] { verrou.lock(); defer { verrou.unlock() }; return _pauses }
        func lire() -> Date { verrou.lock(); defer { verrou.unlock() }; return maintenant }
        func pause(_ d: TimeInterval) {
            verrou.lock(); _pauses.append(d); maintenant += d; verrou.unlock()
        }
    }

    private let slack = ApplicationInstallee(
        id: "/Applications/Slack.app", url: URL(fileURLWithPath: "/Applications/Slack.app"),
        nom: "Slack", identifiant: "com.tinyspeck.slackmacgap", version: "4.0",
        teamID: nil, appartientAUtilisateur: true)

    private let principal = "/Applications/Slack.app/Contents/MacOS/Slack"
    private let helper = "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper"

    private func arret(_ s: Systeme, _ t: Temps) -> ArretApplication {
        let kill = KillAction(nomDuProcessus: s.nom, dateDeLancement: { _ in nil },
                              envoyerSignal: s.envoyer, estVivant: s.vivant,
                              pidCourant: 999, delaiAvantKill: 0)
        return ArretApplication(processus: s.lister, chemin: s.chemin, demanderFermeture: s.fermer,
                                echantillon: s.echantillon, arret: kill, attente: 10,
                                horloge: t.lire, pause: t.pause)
    }

    func testAucunProcessusDansLePaquet() {
        let s = Systeme([.init(pid: 50, chemin: "/usr/bin/top")])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack), .aucunProcessus)
        XCTAssertTrue(s.fermetures.isEmpty)
        XCTAssertTrue(s.signaux.isEmpty)
        XCTAssertTrue(t.pauses.isEmpty)
    }

    func testLaDemandeDeFermetureSuffit() {
        let s = Systeme([.init(pid: 10, chemin: principal)], partentALaFermeture: [10])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack), .arretee)
        XCTAssertEqual(s.fermetures, [10])
        XCTAssertTrue(s.signaux.isEmpty, "aucun signal quand la fermeture a suffi")
        XCTAssertTrue(s.echantillons.isEmpty)
    }

    // Le helper est liste en premier : la demande de fermeture va quand meme
    // a l'executable principal (Contents/MacOS/...). Le helper qui survit a
    // l'attente bornee est arrete par KillAction.
    func testHelperSurvivantArreteParKillAction() {
        let s = Systeme([.init(pid: 11, chemin: helper), .init(pid: 10, chemin: principal)],
                        partentALaFermeture: [10], obeissentASigterm: [11])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack), .arretee)
        XCTAssertEqual(s.fermetures, [10])
        XCTAssertEqual(s.signaux.map(\.pid), [11])
        XCTAssertEqual(s.signaux.map(\.sig), [SIGTERM])
        // Attente bornee : sondage toutes les 0,25 s jusqu'a 10 s, pas plus.
        XCTAssertTrue(t.pauses.allSatisfy { $0 == 0.25 })
        XCTAssertEqual(t.pauses.count, 40)
    }

    // Sans executable principal en cours, la demande va au premier processus.
    func testSansPrincipalLaFermetureVaAuPremier() {
        let s = Systeme([.init(pid: 11, chemin: helper)], partentALaFermeture: [11])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack), .arretee)
        XCTAssertEqual(s.fermetures, [11])
    }

    // Un refus de KillAction arrete tout immediatement, avec son message,
    // et aucun autre processus n'est touche.
    func testRefusDeKillActionArreteTout() {
        let s = Systeme([.init(pid: 10, chemin: principal, possede: false),
                         .init(pid: 11, chemin: helper)],
                        obeissentASigterm: [10, 11])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack),
                       .refus("Slack (PID 10) : " + KillAction.Refus.nonPossede.message(pid: 10)))
        XCTAssertTrue(s.signaux.isEmpty, "un signal est parti malgre le refus")
        XCTAssertEqual(s.echantillons, [10], "le second processus a ete vise apres un refus")
    }

    // Un processus deja parti entre la liste et l'echantillon n'est pas un
    // refus : il n'y a plus rien a arreter.
    func testEchantillonNulVautProcessusParti() {
        let s = Systeme([.init(pid: 11, chemin: helper)])
        let t = Temps()
        let a = ArretApplication(
            processus: s.lister,
            chemin: s.chemin,
            demanderFermeture: s.fermer,
            echantillon: { [s] pid in
                // Le helper part juste avant d'etre echantillonne.
                s.retirer(pid)
                return nil
            },
            arret: KillAction(nomDuProcessus: s.nom, dateDeLancement: { _ in nil },
                              envoyerSignal: s.envoyer, estVivant: s.vivant,
                              pidCourant: 999, delaiAvantKill: 0),
            attente: 10, horloge: t.lire, pause: t.pause)
        XCTAssertEqual(a.arreter(slack), .arretee)
        XCTAssertTrue(s.signaux.isEmpty)
    }

    // KillAction rend `.disparu` : la cible n'existe plus, c'est le but,
    // pas un refus. La relecture finale confirme.
    func testDisparuVautProcessusParti() {
        let s = Systeme([.init(pid: 11, chemin: helper)])
        let t = Temps()
        let kill = KillAction(
            nomDuProcessus: { [s] pid in s.retirer(pid); return nil },
            dateDeLancement: { _ in nil },
            envoyerSignal: s.envoyer, estVivant: s.vivant,
            pidCourant: 999, delaiAvantKill: 0)
        let a = ArretApplication(processus: s.lister, chemin: s.chemin,
                                 demanderFermeture: s.fermer, echantillon: s.echantillon,
                                 arret: kill, attente: 10, horloge: t.lire, pause: t.pause)
        XCTAssertEqual(kill.arreter(ProcessSample(pid: 99, name: "x", cpu: 0, memMB: 0, score: 0,
                                                  guilty: false, isProtected: false, isOwned: true)),
                       .refuse(.disparu), "le faux KillAction doit bien rendre .disparu")
        XCTAssertEqual(a.arreter(slack), .arretee)
        XCTAssertTrue(s.signaux.isEmpty)
        XCTAssertEqual(s.echantillons, [11])
    }

    // Le PID a ete reattribue entre la liste et l'echantillon : `ps` rend un
    // autre nom. KillAction n'est pas appele (il confirmerait l'intrus) ; le
    // survivant de la liste fait refuser la desinstallation.
    func testEchantillonDUnAutreNomNEstPasArrete() {
        let s = Systeme([.init(pid: 11, chemin: helper)], obeissentASigterm: [11])
        s.echantillonNomme(11, "intrus")
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack),
                       .refus("Slack est toujours en cours d'exécution (un service de l'app la relance peut-être ; redémarrez ou retirez ses services d'abord)."))
        XCTAssertTrue(s.signaux.isEmpty, "KillAction a ete appele sur un intrus")
    }

    // Le chemin relu juste avant l'arret est hors du paquet (exec, ou PID
    // reattribue a un homonyme) : on ne touche a rien.
    func testCheminReluHorsDuPaquetNEstPasArrete() {
        let s = Systeme([.init(pid: 11, chemin: helper)], obeissentASigterm: [11])
        s.relirePlutot(11, "/usr/local/bin/Slack Helper")
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack),
                       .refus("Slack est toujours en cours d'exécution (un service de l'app la relance peut-être ; redémarrez ou retirez ses services d'abord)."))
        XCTAssertTrue(s.signaux.isEmpty, "KillAction a ete appele hors du paquet")
    }

    // Chemin illisible juste avant l'arret : meme prudence.
    func testCheminIllisibleNEstPasArrete() {
        let s = Systeme([.init(pid: 11, chemin: helper)], obeissentASigterm: [11])
        let t = Temps()
        let a = ArretApplication(processus: s.lister, chemin: { _ in nil },
                                 demanderFermeture: s.fermer, echantillon: s.echantillon,
                                 arret: KillAction(nomDuProcessus: s.nom, dateDeLancement: { _ in nil },
                                                   envoyerSignal: s.envoyer, estVivant: s.vivant,
                                                   pidCourant: 999, delaiAvantKill: 0),
                                 attente: 10, horloge: t.lire, pause: t.pause)
        XCTAssertEqual(a.arreter(slack), .refus("Slack est toujours en cours d'exécution (un service de l'app la relance peut-être ; redémarrez ou retirez ses services d'abord)."))
        XCTAssertTrue(s.signaux.isEmpty)
    }

    // KillAction annonce un arret force mais le processus est toujours la a
    // la relecture finale : la desinstallation ne doit pas continuer.
    func testSurvivantFinalEstUnRefus() {
        let s = Systeme([.init(pid: 10, chemin: principal)], immortels: [10])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack),
                       .refus("Slack est toujours en cours d'exécution (un service de l'app la relance peut-être ; redémarrez ou retirez ses services d'abord)."))
        XCTAssertEqual(s.signaux.map(\.sig), [SIGTERM, SIGKILL])
    }

    // Prefixe de composant entier : « Slack Helper.app » n'est pas dans
    // « Slack.app ».
    func testUnPaquetVoisinAuNomPrefixeNEstPasDansLApp() {
        let s = Systeme([.init(pid: 20, chemin: "/Applications/Slack Helper.app/Contents/MacOS/Slack Helper"),
                         .init(pid: 21, chemin: "/Applications/Slack.application/x"),
                         .init(pid: 22, chemin: "/Applications/Slack.app")],
                        obeissentASigterm: [20, 21, 22])
        let t = Temps()
        XCTAssertEqual(arret(s, t).arreter(slack), .aucunProcessus)
        XCTAssertTrue(s.fermetures.isEmpty)
        XCTAssertTrue(s.signaux.isEmpty)
    }

    // Les chemins sont compares normalises.
    func testCheminsNormalises() {
        let s = Systeme([.init(pid: 10, chemin: "/Applications/./Slack.app//Contents/MacOS/Slack")],
                        partentALaFermeture: [10])
        let t = Temps()
        let app = ApplicationInstallee(
            id: "/Applications/Slack.app", url: URL(fileURLWithPath: "/Applications/Slack.app/"),
            nom: "Slack", identifiant: nil, version: nil, teamID: nil,
            appartientAUtilisateur: true)
        XCTAssertEqual(arret(s, t).arreter(app), .arretee)
        XCTAssertEqual(s.fermetures, [10])
    }

    // Lecture seule : la liste reelle contient au moins notre propre
    // processus, avec le chemin de son executable. Rien n'est signale.
    func testListeReelleContientNotreProcessus() {
        let moi = ProcessInfo.processInfo.processIdentifier
        let liste = ArretApplication.processusReels()
        let nous = liste.first { $0.pid == moi }
        XCTAssertNotNil(nous)
        XCTAssertTrue(nous?.chemin.hasPrefix("/") == true)
    }
}

final class KillActionRefusMessageTests: XCTestCase {

    // Le texte affiche par la liste des processus, desormais partage avec la
    // desinstallation : verifie mot pour mot pour que l'extraction ne change
    // rien a l'ecran.
    func testMessagesDesRefus() {
        XCTAssertEqual(KillAction.Refus.pidRecycle.message(pid: 7),
                       "Ce PID a été réattribué à un autre processus depuis l'affichage. "
                       + "Rien n'a été arrêté ; la liste se remettra à jour au prochain relevé.")
        XCTAssertEqual(KillAction.Refus.disparu.message(pid: 7), "Ce processus s'est déjà terminé.")
        XCTAssertEqual(KillAction.Refus.protege.message(pid: 7),
                       "Processus protégé : son arrêt casserait la session ou le système.")
        XCTAssertEqual(KillAction.Refus.nonPossede.message(pid: 7),
                       "Ce processus ne vous appartient pas. "
                       + "Pour l'arrêter depuis un terminal : sudo kill 7")
        XCTAssertEqual(KillAction.Refus.refuseParLeNoyau.message(pid: 7),
                       "Le système a refusé le signal : ce PID n'est plus à votre portée "
                       + "et a pu être réattribué à un autre processus. "
                       + "L'issue de l'arrêt est inconnue. "
                       + "Vérifiez d'abord à qui appartient ce PID : ps -p 7")
        XCTAssertEqual(KillAction.Refus.soiMeme.message(pid: 7),
                       "C'est le processus de cette application.")
        XCTAssertEqual(KillAction.Refus.verificationImpossible.message(pid: 7),
                       "Impossible de vérifier l'identité de ce processus : "
                       + "l'arrêt a été interrompu et son issue est inconnue. "
                       + "Vérifiez la liste au prochain relevé.")
    }
}
