import Darwin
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
    /// `resultatSigterm`/`resultatSigkill` simulent l'issue reelle de `kill`
    /// (`ESRCH`, `EPERM`, ou une erreur non interpretable — ronde de
    /// correction 2, Ruling B).
    final class Signaux: @unchecked Sendable {
        private let verrou = NSLock()
        private var _envoyes: [(pid: Int32, sig: Int32)] = []
        private var _vivantApres = false
        private var _noms: [String?]
        private var _dates: [Int32: Date] = [:]
        private var _resultatSigterm: KillAction.EnvoiSignal = .envoye
        private var _resultatSigkill: KillAction.EnvoiSignal = .envoye

        init(noms: [String?] = [nil]) { self._noms = noms }

        var envoyes: [(pid: Int32, sig: Int32)] {
            verrou.lock(); defer { verrou.unlock() }; return _envoyes
        }
        var vivantApres: Bool {
            get { verrou.lock(); defer { verrou.unlock() }; return _vivantApres }
            set { verrou.lock(); _vivantApres = newValue; verrou.unlock() }
        }
        var resultatSigterm: KillAction.EnvoiSignal {
            get { verrou.lock(); defer { verrou.unlock() }; return _resultatSigterm }
            set { verrou.lock(); _resultatSigterm = newValue; verrou.unlock() }
        }
        var resultatSigkill: KillAction.EnvoiSignal {
            get { verrou.lock(); defer { verrou.unlock() }; return _resultatSigkill }
            set { verrou.lock(); _resultatSigkill = newValue; verrou.unlock() }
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
        func envoyer(_ pid: Int32, _ sig: Int32) -> KillAction.EnvoiSignal {
            verrou.lock()
            _envoyes.append((pid, sig))
            let resultat = sig == SIGTERM ? _resultatSigterm : _resultatSigkill
            verrou.unlock()
            return resultat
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
    // cible reste identifiable a la reverification d'avant SIGKILL, et
    // l'envoi de SIGKILL reussit : l'escalade a bien lieu.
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

    // Suite de l'ordre, spec 16.5 : protege (2) avant soi-meme (3). Le cas ne
    // se produit que si notre propre processus porte un nom protege — inerte
    // aujourd'hui, mais aucun ruling n'a decide de l'inverser, et c'est la
    // raison la plus dure qui doit s'afficher (Ruling 35).
    func testUnProcessusProtegeEtSoiMemeSignaleLaProtection() {
        let s = Signaux(noms: ["Terminal"])
        let r = action(signaux: s, pidCourant: 777)
            .arreter(cible(pid: 777, name: "Terminal"))
        XCTAssertEqual(r, .refuse(.protege))
        XCTAssertTrue(s.envoyes.isEmpty)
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

    // Ruling A (ronde de correction 2) : entre le controle d'avant SIGTERM et
    // celui d'avant SIGKILL, le nom devient illisible alors que le processus
    // est toujours vivant (`estVivant` dit vrai). On ne peut plus dire si
    // c'est encore la cible d'origine : annoncer `.arrete` mentirait sur un
    // processus dont on sait, a l'instant meme, qu'il tourne. Le refus doit
    // le dire, pas le taire derriere une desescalade silencieuse.
    func testReverificationVerificationImpossibleAvantSigkillNeSeRendPasCommeArrete() {
        let s = Signaux(noms: ["php-fpm", nil])
        s.vivantApres = true
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.verificationImpossible),
                       "le processus est vivant : ni arrete, ni SIGKILL a l'aveugle")
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM],
                       "identite non confirmee : pas de SIGKILL sans savoir a qui il s'adresse")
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

    // Ruling C (ronde de correction 2) : la cible porte une date de
    // lancement connue, mais la relecture actuelle echoue completement
    // (`dateDeLancement` rend `nil`, ex. `sysctl` en echec). Une date
    // illisible n'est pas une date qui correspond : confirmer l'identite ici
    // reviendrait a dire "verifie" alors qu'on n'a rien pu verifier.
    func testDateDeLancementIllisibleNeConfirmePasLIdentite() {
        let s = Signaux(noms: ["php-fpm"]) // aucune date enregistree pour le pid
        let r = action(signaux: s)
            .arreter(cible(startedAt: Date(timeIntervalSince1970: 1_000)))
        XCTAssertEqual(r, .refuse(.verificationImpossible))
        XCTAssertTrue(s.envoyes.isEmpty)
    }

    // Ruling B (ronde de correction 2) : ESRCH sur SIGTERM dit que la cible
    // est deja morte, pour une raison etrangere a nous. Rien a attendre,
    // rien a forcer.
    func testEchecCibleAbsenteSurSigtermRendArreteSansSigkill() {
        let s = Signaux(noms: ["php-fpm"])
        s.resultatSigterm = .cibleAbsente
        s.vivantApres = true // si le code ignorait l'echec, il escaladerait
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Ruling B : EPERM sur SIGTERM dit que la cible est VIVANTE mais hors de
    // notre portee (ex. PID reattribue a un processus root dans la fenetre
    // residuelle). Ce n'est pas un arret : le signal n'est jamais parti.
    //
    // Et ce n'est pas non plus `.nonPossede` (revue finale, 7e cas de refus) :
    // `.nonPossede` sort du controle `isOwned`, apres une identite tout juste
    // verifiee, et son message conseille `sudo kill`. Ici c'est le NOYAU qui
    // refuse, et la cause probable est justement un PID reattribue — conseiller
    // d'elever les privileges reviendrait a faire reussir a la main ce que ce
    // refus vient d'empecher.
    func testEchecNonAutoriseSurSigtermRendRefusParLeNoyauSansSigkill() {
        let s = Signaux(noms: ["php-fpm"])
        s.resultatSigterm = .nonAutorise
        s.vivantApres = true
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.refuseParLeNoyau))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Le refus du noyau et le refus de propriete ne doivent jamais se
    // confondre : celui-ci sort avant tout signal, celui-la seulement apres
    // une tentative d'envoi.
    func testNonPossedeNeSortQueDuControleIsOwned() {
        let s = Signaux(noms: ["mysqld"])
        let r = action(signaux: s).arreter(cible(name: "mysqld", possede: false))
        XCTAssertEqual(r, .refuse(.nonPossede))
        XCTAssertTrue(s.envoyes.isEmpty, "aucun signal ne doit partir sur ce chemin")
    }

    // Ruling B : une erreur non interpretable sur SIGTERM ne doit etre lue
    // ni comme un arret, ni comme un refus definitif — juste comme une
    // incertitude qui se dit.
    func testEchecInconnuSurSigtermRendVerificationImpossible() {
        let s = Signaux(noms: ["php-fpm"])
        s.resultatSigterm = .echecInconnu
        s.vivantApres = true
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.verificationImpossible))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM])
    }

    // Meme mapping cote SIGKILL : `.arrete(force: true)` seulement si
    // l'envoi a reellement reussi, jamais jete comme avant cette ronde.
    //
    // C'est le chemin le plus delicat des deux : notre SIGTERM est deja parti
    // et a pu faire son effet, donc le message de ce refus ne doit revendiquer
    // aucune issue — pas plus qu'il ne doit conseiller `sudo kill` sur un PID
    // que le noyau vient de nous refuser.
    func testSigkillNonAutoriseRendRefusParLeNoyauMemeApresSigtermReussi() {
        let s = Signaux(noms: ["php-fpm", "php-fpm"])
        s.vivantApres = true
        s.resultatSigkill = .nonAutorise
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.refuseParLeNoyau))
        XCTAssertEqual(s.envoyes.map(\.sig), [SIGTERM, SIGKILL])
    }

    func testSigkillCibleAbsenteRendArreteSansForcer() {
        let s = Signaux(noms: ["php-fpm", "php-fpm"])
        s.vivantApres = true
        s.resultatSigkill = .cibleAbsente
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .arrete(force: false))
    }

    func testSigkillEchecInconnuRendVerificationImpossible() {
        let s = Signaux(noms: ["php-fpm", "php-fpm"])
        s.vivantApres = true
        s.resultatSigkill = .echecInconnu
        let r = action(signaux: s).arreter(cible())
        XCTAssertEqual(r, .refuse(.verificationImpossible))
    }

    // Ruling E (ronde de correction 2) : kill(pid, 0) rend EPERM sur un
    // processus vivant qui ne nous appartient pas. PID 1 (launchd)
    // appartient a root et est toujours vivant sur macOS : sonder son
    // existence par signal 0 ne lui envoie jamais rien de plus qu'un signal
    // nul (c'est sa definition), ce test ne "tue" donc rien au sens ou
    // `arreter(_:)` l'entend.
    func testEstProcessusVivantLitEpermCommeVivant() throws {
        try XCTSkipIf(getuid() == 0, "ce test verifie le cas EPERM, invalide en root")
        // `errno` est capture dans une locale immediatement apres l'appel,
        // avant toute assertion XCTest : la machinerie d'assertion peut en
        // theorie ecrire dans `errno` entre deux lignes, et la lire apres
        // coup risquerait de constater une precondition qui n'est plus celle
        // observee au moment de l'appel (ronde de correction 3).
        let resultat = kill(1, 0)
        let erreur = errno
        XCTAssertNotEqual(resultat, 0, "precondition : pas les droits sur launchd")
        XCTAssertEqual(erreur, EPERM, "precondition : l'echec attendu est EPERM")
        XCTAssertTrue(KillAction.estProcessusVivant(1),
                      "un processus root vivant ne doit pas etre lu comme mort")
    }
}
