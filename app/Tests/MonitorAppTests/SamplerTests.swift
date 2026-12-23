import XCTest
@testable import MonitorApp
@testable import MonitorCore

/// Source de test : rend ce qu'on lui dit, compte ce qu'on lui demande.
///
/// Ronde de correction de la tache 4 : le protocole distingue maintenant
/// `snapshot()` et `refreshProcesses()`. Les compteurs sont accessibles
/// depuis le fil `@MainActor` du test alors qu'ils sont incrementes depuis
/// les fils detaches du `Sampler` : un `NSLock` les protege, sans quoi les
/// tests de cadence ajoutes ici compteraient faux (Mineur 10 de la relecture).
final class FakeSource: MetricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshotCount = 0
    private var _refreshCount = 0
    private var _erreurALaProchaine = false

    /// Delai simule par `refreshProcesses()` : sert a verifier que les
    /// jauges continuent de battre pendant que la liste de processus est
    /// lente a revenir (la propriete centrale du composant, spec 16.3).
    var refreshDelay: TimeInterval = 0

    /// Source dont `host_statistics64` ne repond jamais : sert a verifier que
    /// l'anneau de la memoire avance quand meme, au meme rythme que les autres.
    var memoireMuette = false

    var erreurALaProchaine: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _erreurALaProchaine }
        set { lock.lock(); _erreurALaProchaine = newValue; lock.unlock() }
    }

    var snapshotCount: Int { lock.lock(); defer { lock.unlock() }; return _snapshotCount }
    var refreshCount: Int { lock.lock(); defer { lock.unlock() }; return _refreshCount }

    /// Releve de `snapshotCount` au debut et a la fin du sommeil simule par
    /// `refreshDelay` dans `refreshProcesses()` : la preuve qu'un tour de
    /// jauge a atterri PENDANT ce sommeil ne doit dependre d'aucune horloge
    /// cote test — une machine dix fois plus lente ralentit les deux cotes
    /// dans le meme rapport, alors qu'une fenetre d'observation fixe, elle,
    /// ne ralentit pas avec la machine (revue coordinateur). `nil` tant
    /// qu'aucun sommeil n'a eu lieu.
    private var _snapshotCountAuDebutDuSommeil: Int?
    private var _snapshotCountALaFinDuSommeil: Int?

    var snapshotCountAuDebutDuSommeil: Int? {
        lock.lock(); defer { lock.unlock() }; return _snapshotCountAuDebutDuSommeil
    }
    var snapshotCountALaFinDuSommeil: Int? {
        lock.lock(); defer { lock.unlock() }; return _snapshotCountALaFinDuSommeil
    }

    struct Boom: Error {}

    func snapshot() throws -> Snapshot {
        lock.lock()
        _snapshotCount += 1
        let echoue = _erreurALaProchaine
        // Comme toute source honnete, le premier instantane n'a pas
        // d'occupation CPU a rendre : un taux se calcule entre deux releves de
        // compteurs cumules, et le premier appel n'en a qu'un (revue finale,
        // I4). C'est ce qui rend testable la publication d'un instantane a
        // `cpu == nil` sans passer par `NativeSource`.
        let premier = _snapshotCount == 1
        if echoue { _erreurALaProchaine = false }
        lock.unlock()
        if echoue { throw Boom() }

        let t = Date()
        return Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: premier ? nil : CPUSample(busy: 42, user: 30, system: 12, idle: 58),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 12, trend: .stable),
            memory: memoireMuette
                    ? nil
                    : MemorySample(usedMB: 8192, totalMB: 16384, wiredMB: 1024,
                                   compressedMB: 512, percent: 50),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [Diagnostic(code: "all_clear", severity: 0, message: "ok")],
            verdict: .sain)
    }

    func refreshProcesses() throws {
        if refreshDelay > 0 {
            lock.lock(); _snapshotCountAuDebutDuSommeil = _snapshotCount; lock.unlock()
            Thread.sleep(forTimeInterval: refreshDelay)
            lock.lock(); _snapshotCountALaFinDuSommeil = _snapshotCount; lock.unlock()
        }
        lock.lock()
        _refreshCount += 1
        lock.unlock()
    }
}

@MainActor
final class SamplerTests: XCTestCase {

    // Modele : testUneErreurNEffacePasLEtat (revue de fiabilite des tests,
    // 2026-08-18). Chaque tour de jauge est un aller-retour MainActor ->
    // tache detachee -> MainActor ; rien ne garantit ce debit sur une
    // machine bridee, donc un delai fixe peut s'ecouler sans que le nombre
    // de tours attendu ait eu lieu, et un test rougirait a tort. Sonde une
    // condition jusqu'a une echeance bornee au lieu de dormir un temps fixe :
    // rend vrai des que la condition est observee, faux si l'echeance est
    // atteinte d'abord — un rouge franc, jamais un vert par accident. Ne
    // sonde que sur la propriete que le test existe pour verifier ; un
    // compte exact n'est asserte qu'ensuite, et seulement quand ce compte
    // EST la propriete testee.
    private func attendre(delaiMax: TimeInterval = 5.0, pas: TimeInterval = 0.005,
                          _ condition: () -> Bool) async -> Bool {
        let echeance = Date().addingTimeInterval(delaiMax)
        while Date() < echeance {
            if condition() { return true }
            try? await Task.sleep(for: .seconds(pas))
        }
        return condition()
    }

    // Pour testStopArreteLesHorloges : un delai de grace fixe parie sur une
    // duree d'atterrissage d'une tache detachee deja en vol, que rien ne
    // borne (`Task.detached` n'est pas un enfant, l'annulation ne l'atteint
    // pas). La preuve correcte n'est pas une duree mais une stabilite :
    // plusieurs releves consecutifs identiques, espaces plus large que toute
    // cadence testee ici, prouvent que plus rien n'atterrit. Rend le dernier
    // compte stable, ou nil si aucune stabilite n'est atteinte avant
    // l'echeance (l'horloge tourne encore).
    private func attendreCompteurStable(delaiMax: TimeInterval = 5.0, pas: TimeInterval = 0.15,
                                        releveConsecutifsRequis: Int = 3,
                                        _ compte: () -> Int) async -> Int? {
        let echeance = Date().addingTimeInterval(delaiMax)
        var precedent = compte()
        var stablesDeSuite = 1
        while Date() < echeance {
            try? await Task.sleep(for: .seconds(pas))
            let actuel = compte()
            if actuel == precedent {
                stablesDeSuite += 1
                if stablesDeSuite >= releveConsecutifsRequis { return actuel }
            } else {
                precedent = actuel
                stablesDeSuite = 1
            }
        }
        return nil
    }

    // La regle de la spec 16.3 : jamais plus d'un quart du temps passe dans ps,
    // jamais moins de 2 s entre deux listes, jamais plus de 15 s.
    func testCadenceDesProcessusSAutoLimite() {
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 0.25), 2.0, accuracy: 0.001,
                       "machine saine : le plancher de 2 s s'applique")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 1.3), 5.2, accuracy: 0.001,
                       "machine bridee : quatre fois le cout mesure")
        XCTAssertEqual(Sampler.nextProcessDelay(cost: 10), 15.0, accuracy: 0.001,
                       "machine tres lente : le plafond evite que la liste derive")
    }

    func testLEtatEstPublie() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()

        // Le premier tour publie un CPU absent (voir FakeSource) : la
        // propriete verifiee est qu'un DEUXIEME tour a atterri, pas qu'une
        // fenetre de temps s'est ecoulee.
        let vu = await attendre { sampler.latest?.cpu?.busy != nil }
        sampler.stop()

        XCTAssertTrue(vu, "aucun deuxieme tour de jauge observe avant l'echeance")
        XCTAssertNotNil(sampler.latest)
        XCTAssertEqual(sampler.latest?.cpu?.busy, 42)
        XCTAssertGreaterThan(source.snapshotCount, 1)
    }

    // Remplace testLePremierTourDeJaugeNEstPasPublie (revue finale, I4). La
    // garde d'amorcage du `Sampler` a disparu : elle vivait dans la mauvaise
    // couche et ne couvrait que le tour 1. Le premier instantane est donc
    // publie — mais avec son occupation CPU absente, jamais un zero fabrique.
    // Le perdre serait tout aussi faux : la memoire, le swap, le bridage et la
    // liste, eux, sont mesures des le premier tour.
    func testLePremierInstantaneEstPublieAvecUnCpuAbsent() async throws {
        let source = FakeSource()
        // Intervalle large : le prochain tour n'arrive pas avant plusieurs
        // secondes, largement apres qu'on ait constate et arrete la
        // sonde ci-dessous — pas de course a gagner contre un second tour.
        let sampler = Sampler(source: source, gaugeInterval: 5.0)
        sampler.start()

        // Ce qui compte est que le premier instantane soit publie, pas
        // combien de fois snapshot() a ete appele : sonder ce dernier
        // serait une borne haute accidentelle, sans rapport avec la
        // propriete verifiee (revue coordinateur, 2026-08-18).
        let publie = await attendre { sampler.latest != nil }
        sampler.stop()

        XCTAssertTrue(publie, "le premier instantane n'a jamais ete publie")
        let premier = try XCTUnwrap(sampler.latest,
                                    "le premier instantane a ete perdu")
        XCTAssertNil(premier.cpu,
                     "le premier tour ne peut pas connaitre d'occupation CPU")
        XCTAssertEqual(premier.memory?.percent, 50,
                       "le reste de l'instantane, lui, est bien mesure")
    }

    // Les sparklines se nourrissent des jauges, une valeur par tour.
    func testLHistoriqueSeRemplit() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()

        let rempli = await attendre { sampler.cpuHistory.count > 1 }
        sampler.stop()

        XCTAssertTrue(rempli, "l'historique CPU n'a jamais depasse un point")
        XCTAssertGreaterThan(sampler.cpuHistory.count, 1)
        XCTAssertEqual(sampler.cpuHistory.last ?? nil, 42)
        XCTAssertEqual(sampler.memHistory.last ?? nil, 50)
    }

    // Les cinq jauges doivent toutes avoir leur courbe (exigence ajoutee a la
    // tache 8) : SWAP et BRIDAGE ne doivent plus rester des bandes vides en
    // permanence.
    func testLHistoriqueSwapEtBridageSeRemplitAussi() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()

        let rempli = await attendre {
            sampler.swapHistory.count > 1 && sampler.throttleHistory.count > 1
        }
        sampler.stop()

        XCTAssertTrue(rempli, "les historiques swap/bridage n'ont jamais depasse un point")
        XCTAssertGreaterThan(sampler.swapHistory.count, 1)
        XCTAssertEqual(sampler.swapHistory.last ?? nil, 0)
        XCTAssertGreaterThan(sampler.throttleHistory.count, 1)
        XCTAssertEqual(sampler.throttleHistory.last ?? nil, 100)
    }

    // Revue finale (I1) : les anneaux n'etaient nourris que quand la mesure
    // existait. Un trou etait donc trace comme un segment droit entre l'avant
    // et l'apres — indiscernable d'une memoire parfaitement stable — et les
    // cinq courbes perdaient leur axe des temps commun : apres 60 s de memoire
    // muette, la courbe memoire commencait 7 minutes en arriere quand celle du
    // CPU commencait a 6, cote a cote, a la meme largeur.
    func testLesAnneauxSontNourrisMemeQuandLaMesureManque() async throws {
        let source = FakeSource()
        source.memoireMuette = true
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()

        let rempli = await attendre { sampler.memHistory.count > 1 }
        sampler.stop()

        XCTAssertTrue(rempli, "l'anneau memoire n'avance pas quand la mesure manque")
        XCTAssertGreaterThan(sampler.memHistory.count, 1,
                             "l'anneau memoire n'avance pas quand la mesure manque")
        XCTAssertEqual(sampler.memHistory.count, sampler.cpuHistory.count,
                       "les cinq courbes ont perdu leur axe des temps commun")
        XCTAssertTrue(sampler.memHistory.allSatisfy { $0 == nil },
                      "une mesure absente a ete remplacee par une valeur")
        XCTAssertTrue(sampler.cpuHistory.dropFirst().allSatisfy { $0 == 42 },
                      "les autres courbes, elles, gardent leurs mesures")
    }

    // Le premier tour n'a pas d'occupation CPU (voir FakeSource) : c'est un
    // trou en tete d'anneau, pas un point manquant qui decalerait la courbe.
    func testLeTrouDuPremierTourEstPousseDansLAnneau() async throws {
        let sampler = Sampler(source: FakeSource(), gaugeInterval: 0.05)
        sampler.start()

        let unPoint = await attendre { !sampler.cpuHistory.isEmpty }
        sampler.stop()

        XCTAssertTrue(unPoint, "aucun point n'a jamais ete pousse dans l'anneau")
        XCTAssertEqual(sampler.cpuHistory.first ?? 0, nil,
                       "le premier point doit etre un trou, pas une mesure")
        XCTAssertEqual(sampler.cpuHistory.count, sampler.memHistory.count)
    }

    // Revue finale (C3) : `max(0, intervalle - cout)` n'avait aucun plancher.
    // Des qu'un tour coutait une seconde ou plus, le sommeil valait zero et la
    // boucle repartait immediatement, sans borne — or un tour lance
    // `pmset -g therm` a chaque passage quand le CPU est bride. Le moniteur
    // s'auto-amplifiait donc exactement sur la machine qu'il existe pour
    // observer.
    func testLeSommeilDesJaugesAUnPlancher() {
        XCTAssertEqual(Sampler.gaugeSleep(interval: 1, cost: 0.1), 0.9,
                       accuracy: 0.001, "machine saine : le cout est deduit")
        XCTAssertEqual(Sampler.gaugeSleep(interval: 1, cost: 1.0), 0.25,
                       accuracy: 0.001, "un tour a 1 s ne doit pas repartir aussitot")
        XCTAssertEqual(Sampler.gaugeSleep(interval: 1, cost: 30), 0.25,
                       accuracy: 0.001, "le plancher tient quel que soit le cout")
        XCTAssertGreaterThan(Sampler.gaugeSleep(interval: 2, cost: 10), 0,
                             "le plancher suit l'intervalle configure")
    }

    // Un echantillon en echec ne casse pas la boucle et n'efface rien : une
    // fenetre vide serait indiscernable d'une machine eteinte.
    func testUneErreurNEffacePasLEtat() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(150))
        source.erreurALaProchaine = true

        // Attente active plutot que delai fixe : a cette cadence (50 ms),
        // lastError redevient nil des le tour suivant celui en echec (dernier
        // etat, par conception). Un delai fixe, meme allonge, observe alors
        // presque toujours un etat deja reefface par un succes ulterieur —
        // ce n'est pas une instabilite que resout un delai plus long, il faut
        // observer l'etat au plus tot apres l'echec. Le sondage est borne
        // (2 s) pour echouer franchement si l'erreur n'est jamais signalee.
        var erreurVue = false
        for _ in 0..<400 {
            if sampler.lastError != nil { erreurVue = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(erreurVue, "l'erreur n'est pas signalee")
        XCTAssertNotNil(sampler.latest, "l'etat precedent a ete efface par une erreur")

        // Le commentaire de ce test annonce que la boucle ne casse pas : ni
        // la version d'origine ni la premiere reecriture ne le verifiaient.
        // Le tour suivant doit reussir et effacer lastError.
        var repartie = false
        for _ in 0..<400 {
            if sampler.lastError == nil { repartie = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        sampler.stop()

        XCTAssertTrue(repartie, "la boucle ne redemarre pas apres l'echec")
    }

    func testStopArreteLesHorloges() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()
        try await Task.sleep(for: .milliseconds(200))
        sampler.stop()

        // `stop()` annule les boucles mais n'attend pas le tour deja en vol :
        // la collecte tourne sur une tache detachee (`Task.detached`, pas un
        // enfant de la tache annulee), et son compteur peut s'incrementer
        // apres l'annulation, sans borne connue sur le delai. Ce qu'on doit
        // verifier n'est pas "aucun tour ne finit apres stop()" mais "aucun
        // tour ne DEMARRE apres stop()" : au plus UN tour peut donc encore
        // etre en vol par horloge au moment de l'appel (la boucle reverifie
        // `Task.isCancelled` avant de relancer). La preuve n'est pas une
        // duree de grace fixe (pari perdant sous ordonnanceur charge) mais
        // une stabilite : plusieurs releves consecutifs identiques, espaces
        // plus large que la cadence de jauge testee ici.
        //
        // Limite honnete (revue coordinateur, 2026-08-18), heritee de la
        // version d'origine et non introduite ici : cette stabilite ne
        // demontre l'arret que pour l'horloge des JAUGES. Pour celle des
        // PROCESSUS, ce n'est pas seulement que la fenetre choisie ne peut
        // pas distinguer un arret reel d'une horloge non annulee — elle NE
        // PEUT PAS ECHOUER, quelle que soit la fenetre choisie ici : trois
        // releves espaces de 150 ms tiennent dans 450 ms, alors qu'une
        // horloge processus non annulee passe 1,7 s sur les 2 s de sa
        // propre cadence sans bouger. La stabilite y est donc trouvee
        // systematiquement, meme si `stop()` ne faisait rien. Seule la
        // moitie `snapshotsStables` demontre reellement l'arret ; prouver
        // aussi celle des processus demanderait une fenetre d'observation
        // superieure a `Sampler.minProcessDelay` (2 s), pas quelques
        // releves a 150 ms.
        let snapshotsStables = await attendreCompteurStable { source.snapshotCount }
        let refreshsStables = await attendreCompteurStable { source.refreshCount }

        XCTAssertNotNil(snapshotsStables,
                        "l'horloge des jauges tourne encore apres stop()")
        XCTAssertNotNil(refreshsStables,
                        "l'horloge des processus tourne encore apres stop()")
    }

    // Rien ne verifiait explicitement que l'horloge des jauges appelle
    // snapshot() et celle des processus refreshProcesses() : intervertir les
    // deux dans start() laissait les autres tests verts tout en relancant ps
    // a la cadence des jauges, ce qui detruit la raison d'etre de la tache.
    func testChaqueHorlogeAppelleLeBonVerbe() async throws {
        let source = FakeSource()
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        let debut = Date()
        sampler.start()

        // Deux proprietes distinctes, deux traitements distincts (revue
        // coordinateur, 2026-08-18) : un sondage borne remplace une fenetre
        // fixe seulement pour une BORNE BASSE ("au moins N tours"), qu'une
        // machine lente ne peut que retarder. Il ne doit jamais raccourcir
        // la fenetre d'une BORNE HAUTE ("pas plus de N"), qu'une machine
        // lente ne peut de toute facon pas mettre en defaut.
        //
        // `snapshotCount > 1` est une borne basse : sonder jusqu'a la voir
        // est correct et tolerant a une machine lente.
        let deuxTours = await attendre { sampler.latest?.cpu?.busy != nil }
        let snapshotCount = source.snapshotCount

        // `refreshCount == 1` est une borne haute : elle EST la propriete
        // testee (le plancher de 2 s de l'horloge processus,
        // Sampler.minProcessDelay). La verifier exige d'avoir vraiment
        // laisse s'ecouler une duree reelle proche du plancher SANS
        // atteindre celui-ci — un sondage qui sort des qu'un deuxieme tour
        // de jauge est vu (~55 ms a 50 ms de cadence) ne le fait pas : il
        // relevait refreshCount 55 ms apres start(), pas 300 ms, et ne
        // prouvait plus rien sur le plancher lui-meme. La fenetre reste
        // donc FIXE ici, mesuree depuis `debut` (et non depuis maintenant,
        // pour que le temps deja passe dans le sondage ci-dessus compte).
        let ecoule = Date().timeIntervalSince(debut)
        let reste = Sampler.minProcessDelay * 0.75 - ecoule
        if reste > 0 { try await Task.sleep(for: .seconds(reste)) }
        let refreshCount = source.refreshCount
        sampler.stop()

        XCTAssertTrue(deuxTours,
                      "moins de deux tours de jauge observes sous le plancher de 2 s")
        XCTAssertGreaterThan(snapshotCount, 1,
                             "l'horloge des jauges n'appelle pas snapshot() a sa cadence")
        XCTAssertEqual(refreshCount, 1,
                       "l'horloge des processus a appele refreshProcesses() plus d'une "
                       + "fois avant son propre plancher de 2 s")
    }

    // La propriete centrale du composant : la liste de processus peut couter
    // jusqu'a 1,5 s sans jamais bloquer les jauges. Avant la separation des
    // deux verbes, les deux horloges appelaient la meme methode sur la meme
    // source ; ce test aurait pu rester vert par accident si l'une bloquait
    // l'autre a une cadence qui masquait le probleme. Ici, refreshProcesses()
    // dort volontairement plus longtemps que la fenetre d'observation.
    //
    // Ce test tirait son pouvoir de detection du fait que sa fenetre
    // d'observation (400 ms) restait SOUS les 500 ms simules par
    // `refreshDelay` : un sondage borne generique la detruirait, puisqu'une
    // implementation serialisee finirait, elle aussi, par montrer plus d'un
    // tour de jauge — juste plus tard. La propriete visee n'est pas une
    // duree, c'est qu'au moins un tour de jauge atterrisse PENDANT que
    // `refreshProcesses()` est encore en vol. `FakeSource` releve donc
    // elle-meme `snapshotCount` au debut et a la fin de son sommeil ; un
    // ecart entre les deux prouve la concurrence sans dependre d'aucune
    // horloge de test — une machine dix fois plus lente ralentit les deux
    // cotes dans le meme rapport, et une implementation serialisee echoue
    // toujours puisqu'aucun tour de jauge ne peut atterrir tant que le
    // rafraichissement bloque (revue coordinateur, 2026-08-18).
    func testLesJaugesContinuentPendantUneListeLente() async throws {
        let source = FakeSource()
        source.refreshDelay = 0.5
        let sampler = Sampler(source: source, gaugeInterval: 0.05)
        sampler.start()

        let sommeilTermine = await attendre { source.snapshotCountALaFinDuSommeil != nil }
        sampler.stop()

        XCTAssertTrue(sommeilTermine,
                      "refreshProcesses() n'a jamais fini son sommeil simule")
        let avant = try XCTUnwrap(source.snapshotCountAuDebutDuSommeil)
        let apres = try XCTUnwrap(source.snapshotCountALaFinDuSommeil)
        // `avant + 1` plutot que `avant` : une implementation correcte en
        // produit une dizaine sur les 500 ms du sommeil simule (cadence de
        // 50 ms), un seul tour suffirait deja a distinguer d'une boucle
        // serialisee mais durcit le filet a cout nul (revue coordinateur,
        // 2026-08-18).
        XCTAssertGreaterThan(apres, avant + 1,
                             "moins de deux tours de jauge ont atterri pendant que "
                             + "refreshProcesses() dormait : les jauges se sont "
                             + "arretees pendant la collecte des processus")
    }
}
