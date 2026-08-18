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
    ///
    /// `noms` est une sequence consommee dans l'ordre par `nomDuProcessus` :
    /// un seul element repete indefiniment une fois epuise, plusieurs
    /// elements simulent le nom qui change entre le controle d'avant
    /// `SIGTERM` et celui d'avant `SIGKILL` (ronde de correction 1).
    final class Signaux: @unchecked Sendable {
        private let verrou = NSLock()
        private var _envoyes: [(pid: Int32, sig: Int32)] = []
        private var _vivantApres = false
        private var _noms: [String?]
        private var _dates: [Int32: Date] = [:]
        private var _echecSigterm = false

        init(noms: [String?] = [nil]) { self._noms = noms }

        var envoyes: [(pid: Int32, sig: Int32)] {
            verrou.lock(); defer { verrou.unlock() }; return _envoyes
        }
        var vivantApres: Bool {
            get { verrou.lock(); defer { verrou.unlock() }; return _vivantApres }
            set { verrou.lock(); _vivantApres = newValue; verrou.unlock() }
        }
        var echecSigterm: Bool {
            get { verrou.lock(); defer { verrou.unlock() }; return _echecSigterm }
            set { verrou.lock(); _echecSigterm = newValue; verrou.unlock() }
        }

        func date(pour pid: Int32, _ date: Date?) {
            verrou.lock(); _dates[pid] = date; verrou.unlock()
        }

        func nomSuivant(_ pid: Int32) -> String? {
            verrou.lock(); defer { verrou.unlock() }
            guard !_noms.isEmpty else { return nil }
            if _noms.count > 1 { return _noms.removeFirst() }
            return _noms[0]
        }
        func dateActuelle(_ pid: Int32) -> Date? {
            verrou.lock(); defer { verrou.unlock() }; return _dates[pid]
        }
        func envoyer(_ pid: Int32, _ sig: Int32) -> Bool {
            verrou.lock()
            _envoyes.append((pid, sig))
            let echoue = sig == SIGTERM && _echecSigterm
            verrou.unlock()
            return !echoue
        }
        func estVivant(_ pid: Int32) -> Bool { vivantApres }
    }

    private func action(signaux: Signaux, pidCourant: Int32 = 999) -> KillAction {
        KillAction(
            nomDuProcessus: { signaux.nomSuivant($0) },
            dateDeLancement: { signaux.dateActuelle($0) },
            envoyerSignal: signaux.envoyer,
            estVivant: signaux.estVivant,
            pidCourant: pidCourant,
            delaiAvantKill: 0)
    }

    private func cible(pid: Int32 = 4242, name: String = "php-fpm",
                       protege: Bool = false, possede: Bool = true,
                       startedAt: Date? = nil) -> ProcessSample {
        ProcessSample(pid: pid, name: name, cpu: 10, memMB: 100, score: 20,
                      guilty: true, isProtected: protege, isOwned: possede,
                      startedAt: startedAt)
    }

    // Le PID a ete reattribue entre l'affichage et le clic : viser ce PID
    // reviendrait a tuer un processus tiers.
    func testRefusPidRecycle() {
        let s = Signaux(noms: ["autre-chose"])
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.pidRecycle))
        XCTAssertTrue(s.envoyes.isEmpty, "un signal est parti malgre le refus")
    }

    // Le processus a disparu de lui-meme : rien a faire, et surtout rien a
    // signaler a un PID qui peut deja avoir ete reattribue. `estVivant` dit
    // mort, comme le nom illisible : les deux s'accordent sur "disparu".
    func testRefusProcessusDisparu() {
        let s = Signaux(noms: [nil])
        s.vivantApres = false
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.disparu))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Le nom n'a pas pu etre relu (ps sature, par exemple) mais le processus
    // est toujours vivant : impossible de dire si c'est encore la cible
    // affichee ou un inconnu qui a recycle son PID. `.disparu` mentirait ici
    // (Ruling 19).
    func testRefusVerificationImpossible() {
        let s = Signaux(noms: [nil])
        s.vivantApres = true
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.verificationImpossible))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusProtege() {
        let s = Signaux(noms: ["WindowServer"])
        let r = action(signaux: s)
            .arreter(cible(pid: 235, name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.protege))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    func testRefusProcessusNonPossede() {
        let s = Signaux(noms: ["mysqld"])
        let r = action(signaux: s)
            .arreter(cible(name: "mysqld", possede: false))
        XCTAssertEqual(r, .refuse(.nonPossede))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // La regle que Scoring avait refuse de porter parce qu'elle l'aurait rendu
    // impur : elle vit ici, dans le composant qui tue.
    func testRefusDeSeTuerSoiMeme() {
        let s = Signaux(noms: ["MonitorMac"])
        let r = action(signaux: s, pidCourant: 777)
            .arreter(cible(pid: 777, name: "MonitorMac"))
        XCTAssertEqual(r, .refuse(.soiMeme))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Le cas nominal : SIGTERM suffit, le processus coopere.
    func testArretPropre() {
        let s = Signaux(noms: ["php-fpm"])
        s.vivantApres = false
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Le cas qui compte : une boucle de crash qui ignore SIGTERM. Sans
    // escalade, l'interface annoncerait un arret qui n'a pas eu lieu. La
    // cible reste identifiable a la reverification d'avant SIGKILL, donc
    // l'escalade a bien lieu.
    func testEscaladeVersSigkill() {
        let s = Signaux(noms: ["php-fpm"])
        s.vivantApres = true
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: true))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM, SIGKILL])
    }

    // L'ordre des refus n'est pas indifferent : un processus protege ET
    // recycle doit signaler le recyclage, qui est le danger immediat.
    func testLeRecyclageEstVerifieEnPremier() {
        let s = Signaux(noms: ["autre"])
        let r = action(signaux: s)
            .arreter(cible(name: "WindowServer", protege: true))
        XCTAssertEqual(r, .refuse(.pidRecycle))
    }

    // Le cas central de la ronde de correction 1 (Ruling 18) : c'est NOTRE
    // SIGTERM qui libere le PID si la cible obtempere. Si le noyau le
    // reattribue pendant les trois secondes d'attente, la reverification
    // d'avant SIGKILL doit le detecter et refuser d'escalader vers un
    // inconnu — sans quoi SIGKILL, ni ignorable ni differable, partirait
    // vers un processus tiers.
    func testReverificationAvantSigkillDetecteLeRecyclagePendantLAttente() {
        let s = Signaux(noms: ["php-fpm", "un-autre-processus"])
        s.vivantApres = true // toujours "vivant" au sens de kill(pid, 0) == 0
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false),
                       "notre SIGTERM a fait son travail ; le PID appartient a un autre processus")
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM],
                       "SIGKILL ne doit jamais partir vers le processus recycle")
    }

    // Deuxieme garde de Ruling 20 : meme nom, mais la date de lancement lue
    // maintenant ne correspond pas a celle capturee au moment de l'affichage.
    // C'est exactement le scenario d'un pool de workers homonymes qui
    // recycle ses PID (l'incident fondateur du projet) : le nom seul ne
    // suffisait pas a le detecter.
    func testComparaisonDeLaDateDeLancementDetecteUnHomonyme() {
        let dateAffichee = Date(timeIntervalSince1970: 1_000)
        let dateActuelle = Date(timeIntervalSince1970: 2_000)
        let s = Signaux(noms: ["php-fpm"])
        s.date(pour: 4242, dateActuelle)
        let r = action(signaux: s)
            .arreter(cible(startedAt: dateAffichee))
        XCTAssertEqual(r, .refuse(.pidRecycle))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Meme date des deux cotes : le cas sain ne doit pas etre bloque par la
    // seconde garde.
    func testMemeDateDeLancementNeBloquePasLeCasSain() {
        let meme = Date(timeIntervalSince1970: 1_000)
        let s = Signaux(noms: ["php-fpm"])
        s.date(pour: 4242, meme)
        s.vivantApres = false
        let r = action(signaux: s).arreter(cible(startedAt: meme))
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Un SIGTERM qui echoue au moment meme de l'envoi (ESRCH en realite) dit
    // que la cible est deja morte, pour une raison etrangere a nous : pas la
    // peine de dormir puis d'annoncer un arret qu'on n'a pas provoque, et
    // surtout pas la peine de considerer SIGKILL.
    func testEchecDeLenvoiDuSigtermNeDeclencheJamaisSigkill() {
        let s = Signaux(noms: ["php-fpm"])
        s.echecSigterm = true
        s.vivantApres = true // si le code ignorait l'echec, il escaladerait
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Fonction de normalisation partagee (Ruling 21) : `parse` et
    // `KillAction.reelle()` doivent produire le meme nom pour un chemin a
    // espaces et pour un chemin degenere. Il n'y a plus qu'une seule
    // fonction ; ce test fige son comportement sur les deux cas qui avaient
    // diverge.
    func testNormalisationDuNomAvecUnCheminAEspaces() {
        XCTAssertEqual(
            ProcessSampler.normalizedName(
                from: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
            "Google Chrome")
    }

    func testNormalisationDuNomAvecUnCheminDegenere() {
        XCTAssertEqual(ProcessSampler.normalizedName(from: "/"), "/")
        XCTAssertEqual(ProcessSampler.normalizedName(from: "sans-slash"), "sans-slash")
    }
}
