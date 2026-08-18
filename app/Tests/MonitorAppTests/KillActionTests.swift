import XCTest
@testable import MonitorApp
@testable import MonitorCore

@MainActor
final class KillActionTests: XCTestCase {

    /// Espion : aucun signal ne part vers un vrai processus.
    ///
    /// `@unchecked Sendable` avec verrou, et non une simple classe : les
    /// fermetures de `KillAction` sont `@Sendable`, donc Swift 6 en
    /// concurrence stricte refuse d'y capturer un objet mutable non protege.
    /// C'est le meme piege qui a mordu au jalon 1.
    final class Signaux: @unchecked Sendable {
        private let verrou = NSLock()
        private var _envoyes: [(pid: Int32, sig: Int32)] = []
        private var _vivantApres = false

        var envoyes: [(pid: Int32, sig: Int32)] {
            verrou.lock(); defer { verrou.unlock() }; return _envoyes
        }
        var vivantApres: Bool {
            get { verrou.lock(); defer { verrou.unlock() }; return _vivantApres }
            set { verrou.lock(); _vivantApres = newValue; verrou.unlock() }
        }
        func envoyer(_ pid: Int32, _ sig: Int32) {
            verrou.lock(); _envoyes.append((pid, sig)); verrou.unlock()
        }
        func estVivant(_ pid: Int32) -> Bool { vivantApres }
    }

    private func action(nomRelu: String?, signaux: Signaux,
                        pidCourant: Int32 = 999) -> KillAction {
        KillAction(nomDuProcessus: { _ in nomRelu },
                   envoyerSignal: signaux.envoyer,
                   estVivant: signaux.estVivant,
                   pidCourant: pidCourant,
                   delaiAvantKill: 0)
    }

    private func cible(pid: Int32 = 4242, name: String = "php-fpm",
                       protege: Bool = false, possede: Bool = true) -> ProcessSample {
        ProcessSample(pid: pid, name: name, cpu: 10, memMB: 100, score: 20,
                      guilty: true, isProtected: protege, isOwned: possede)
    }

    // Le PID a ete reattribue entre l'affichage et le clic : viser ce PID
    // reviendrait a tuer un processus tiers.
    func testRefusPidRecycle() {
        let s = Signaux()
        let r = action(nomRelu: "autre-chose", signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.pidRecycle))
        XCTAssertTrue(s.envoyes.isEmpty, "un signal est parti malgre le refus")
    }

    // Le processus a disparu de lui-meme : rien a faire, et surtout rien a
    // signaler a un PID qui peut deja avoir ete reattribue.
    func testRefusProcessusDisparu() {
        let s = Signaux()
        let r = action(nomRelu: nil, signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.disparu))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusProtege() {
        let s = Signaux()
        let r = action(nomRelu: "WindowServer", signaux: s)
            .arreter(cible(pid: 235, name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.protege))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusNonPossede() {
        let s = Signaux()
        let r = action(nomRelu: "mysqld", signaux: s)
            .arreter(cible(name: "mysqld", possede: false))
        XCTAssertEqual(r, .refuse(.nonPossede))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // La regle que Scoring avait refuse de porter parce qu'elle l'aurait rendu
    // impur : elle vit ici, dans le composant qui tue.
    func testRefusDeSeTuerSoiMeme() {
        let s = Signaux()
        let r = action(nomRelu: "MonitorMac", signaux: s, pidCourant: 777)
            .arreter(cible(pid: 777, name: "MonitorMac"))
        XCTAssertEqual(r, .refuse(.soiMeme))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Le cas nominal : SIGTERM suffit, le processus coopere.
    func testArretPropre() {
        let s = Signaux()
        s.vivantApres = false
        let r = action(nomRelu: "php-fpm", signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Le cas qui compte : une boucle de crash qui ignore SIGTERM. Sans
    // escalade, l'interface annoncerait un arret qui n'a pas eu lieu.
    func testEscaladeVersSigkill() {
        let s = Signaux()
        s.vivantApres = true
        let r = action(nomRelu: "php-fpm", signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: true))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM, SIGKILL])
    }

    // L'ordre des refus n'est pas indifferent : un processus protege ET
    // recycle doit signaler le recyclage, qui est le danger immediat.
    func testLeRecyclageEstVerifieEnPremier() {
        let s = Signaux()
        let r = action(nomRelu: "autre", signaux: s)
            .arreter(cible(name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.pidRecycle))
    }
}
