import XCTest
@testable import MonitorCore

final class ProcessSamplerTests: XCTestCase {

    // Le format de ps est fixe, mais les noms de processus contiennent des
    // espaces, ce qui interdit un decoupage naif sur le blanc.
    func testAnalyseDeLaSortie() {
        let sortie = """
          PID   UID     TIME      RSS COMM
          235   501  1:23.45   776192 /System/Library/.../WindowServer
          558   501    12:03   225280 /Applications/Warp.app/Contents/MacOS/stable
          712   501     0:04    12345 /Applications/Un Nom Avec Espaces.app/Contents/MacOS/bin
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 3)

        XCTAssertEqual(procs[0].pid, 235)
        XCTAssertEqual(procs[0].cpuSeconds, 83.45, accuracy: 0.01)
        XCTAssertEqual(procs[0].rssMB, 758)
        XCTAssertEqual(procs[0].name, "WindowServer")

        XCTAssertEqual(procs[1].cpuSeconds, 723.0, accuracy: 0.01)
        XCTAssertEqual(procs[1].name, "stable")

        // Le nom garde ses espaces, seul le chemin est retire.
        XCTAssertEqual(procs[2].name, "bin")
    }

    func testLigneMalformeeEstIgnoree() {
        let sortie = """
          PID   UID     TIME      RSS COMM
        garbage
          235   501  1:23.45   776192 /usr/bin/truc

          999
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].pid, 235)
    }

    // Format long de ps pour les processus de plus d'une heure.
    func testDureeAvecHeures() {
        let sortie = """
          PID   UID     TIME      RSS COMM
            1     0  2:03:04    10240 /sbin/launchd
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs[0].cpuSeconds, 7384.0, accuracy: 0.01)
    }

    // Integration : la liste reelle doit contenir les processus systeme, sinon
    // le choix de ps contre les API natives n'a plus de raison d'etre.
    func testListeReelleContientLesProcessusSysteme() throws {
        let procs = try ProcessSampler().raw()
        XCTAssertGreaterThan(procs.count, 50)
        XCTAssertTrue(procs.contains { $0.pid == 1 }, "launchd absent")
        XCTAssertTrue(procs.allSatisfy { $0.pid > 0 })
        XCTAssertTrue(procs.allSatisfy { !$0.name.isEmpty })
    }

    // Deux echantillons successifs donnent un pourcentage plausible.
    func testCalculDuPourcentage() throws {
        let s = ProcessSampler()
        _ = try s.sample()
        Thread.sleep(forTimeInterval: 0.5)
        let releve = try s.sample()
        XCTAssertFalse(releve.rates.isEmpty)
        XCTAssertTrue(releve.rates.allSatisfy { $0.cpuPercent >= 0 },
                      "pourcentage negatif")
        XCTAssertTrue(releve.rates.allSatisfy { !$0.cpuPercent.isNaN })
    }

    // Le premier echantillon n'a pas de precedent : il ne doit rien inventer.
    func testPremierEchantillonNeProduitPasDeFauxPourcentages() throws {
        let s = ProcessSampler()
        let releve = try s.sample()
        XCTAssertTrue(releve.rates.allSatisfy { $0.cpuPercent == 0 },
                      "un premier echantillon ne peut pas connaitre de taux")
    }

    // Revue finale (C1) : ces zeros ne doivent pas pouvoir passer pour une
    // mesure. Le releve le dit lui-meme, plutot que de laisser chaque appelant
    // se souvenir de compter ses propres appels.
    func testLePremierReleveSAnnonceCommeAmorcage() throws {
        let s = ProcessSampler()
        XCTAssertTrue(try s.sample().amorcage,
                      "le releve sans reference ne se declare pas amorcage")
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(try s.sample().amorcage,
                       "le second releve a une reference : il mesure vraiment")
    }

    // Un PID recycle par un processus different porte un nom different : rien
    // ne permet de comparer les temps cumules, le taux doit rester a zero
    // plutot que d'inventer un pic comme si l'ancien processus continuait.
    func testPidRecycleAvecNomDifferentDonneZero() {
        let ancien = RawProcess(pid: 999, uid: 0, name: "ancien-processus",
                                cpuSeconds: 0.5, rssMB: 10)
        let nouveau = RawProcess(pid: 999, uid: 0, name: "nouveau-processus",
                                 cpuSeconds: 4.5, rssMB: 10)
        let percent = ProcessSampler.computePercent(previous: ancien,
                                                     current: nouveau,
                                                     elapsed: 1.0)
        XCTAssertEqual(percent, 0)
    }

    // Un PID recycle par un homonyme (meme nom, courant pour des processus
    // auxiliaires relances en boucle) mais dont le temps cumule a diminue est
    // forcement un autre processus : le temps CPU ne decroit jamais pour un
    // meme processus.
    func testPidRecycleAvecTempsCumuleEnBaisseDonneZero() {
        let ancien = RawProcess(pid: 999, uid: 0, name: "meme-nom",
                                cpuSeconds: 10.0, rssMB: 10)
        let nouveau = RawProcess(pid: 999, uid: 0, name: "meme-nom",
                                 cpuSeconds: 2.0, rssMB: 10)
        let percent = ProcessSampler.computePercent(previous: ancien,
                                                     current: nouveau,
                                                     elapsed: 1.0)
        XCTAssertEqual(percent, 0)
    }

    // Meme PID, meme nom, temps cumule qui progresse normalement : le taux se
    // calcule toujours, les deux garde-fous ne doivent pas bloquer le cas sain.
    func testMemeProcessusDonneUnTauxCoherent() {
        let avant = RawProcess(pid: 42, uid: 0, name: "worker",
                               cpuSeconds: 1.0, rssMB: 10)
        let apres = RawProcess(pid: 42, uid: 0, name: "worker",
                               cpuSeconds: 2.0, rssMB: 10)
        let percent = ProcessSampler.computePercent(previous: avant,
                                                     current: apres,
                                                     elapsed: 1.0)
        XCTAssertEqual(percent, 100.0, accuracy: 0.01)
    }

    // parse(_:) est une API publique : sans entete, dropFirst() ne doit pas
    // avaler la seule ligne de donnees disponible.
    func testParseSansEnteteNePerdPasLaLigne() {
        let sortie = "  235   501  1:23.45   776192 /usr/bin/truc"
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].pid, 235)
    }

    // ps n'emet jamais de duree sans ':' ; parseTime doit rejeter ce format,
    // sinon une colonne decalee sur une ligne malformee pourrait passer pour
    // un temps valide.
    func testParseTimeRejetteUneValeurSansDeuxPoints() {
        XCTAssertNil(ProcessSampler.parseTime("42"))
    }

    // Combine au filtre a quatre champs, une ligne dont le temps ne contient
    // aucun ':' est desormais ignoree plutot qu'interpretee comme des secondes.
    func testLigneAvecTempsSansDeuxPointsEstIgnoree() {
        let sortie = """
          PID   UID     TIME      RSS COMM
          235   501       42   776192 /usr/bin/truc
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertTrue(procs.isEmpty)
    }

    // L'uid numerique est compare, jamais le nom : `ps` tronque les noms
    // d'utilisateur longs, et deux comptes peuvent partager un prefixe.
    //
    // Le troisieme champ reste le temps cumule (`MM:SS`), pas `%CPU` : c'est
    // lui qui permet le taux par difference (cf. computePercent), et la spec
    // §3 interdit explicitement de lire `%CPU`, une moyenne depuis le
    // lancement qui masque un pic recent comme une accalmie.
    func testAnalyseLitLUid() {
        let sortie = """
        \u{20}\u{20}PID   UID    TIME    RSS COMM
            1     0    0:00  12000 /sbin/launchd
          523   501    0:02  45000 /Applications/Safari.app/Contents/MacOS/Safari
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 2)
        XCTAssertEqual(procs[0].pid, 1)
        XCTAssertEqual(procs[0].uid, 0)
        XCTAssertEqual(procs[1].uid, 501)
        XCTAssertEqual(procs[1].name, "Safari")
    }

    // Un nom de processus peut contenir des espaces : le decoupage doit
    // s'arreter apres cinq colonnes (pid, uid, time, rss, comm) et laisser
    // le reste intact.
    func testAnalyseAvecUnNomAEspaces() {
        let sortie = """
        \u{20}\u{20}PID   UID    TIME    RSS COMM
          900   501    0:01  10000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].name, "Google Chrome")
        XCTAssertEqual(procs[0].uid, 501)
    }

    // Un nom de processus peut contenir un deux-points : parseTime ne doit
    // analyser que le champ TIME a sa position fixe, jamais le reste de la
    // ligne, sinon un tel nom casserait l'analyse ou serait pris pour un
    // temps.
    func testNomAvecDeuxPointsNeCassePasLAnalyse() {
        let sortie = """
          PID   UID    TIME    RSS COMM
          700   501    0:05   8000 /Applications/Foo:Bar.app/Contents/MacOS/Foo:Bar
        """
        let procs = ProcessSampler.parse(sortie)
        XCTAssertEqual(procs.count, 1)
        XCTAssertEqual(procs[0].name, "Foo:Bar")
        XCTAssertEqual(procs[0].uid, 501)
    }

    // Integration : la machine doit rendre des processus a nous et des
    // processus root, sinon la distinction n'a pas de sens.
    func testLectureReelleDesProprietaires() throws {
        let sampler = ProcessSampler()
        _ = try sampler.sample()
        Thread.sleep(forTimeInterval: 0.3)
        let releve = try sampler.sample()
        let moi = getuid()
        XCTAssertTrue(releve.rates.contains { $0.uid == moi }, "aucun processus a nous")
        XCTAssertTrue(releve.rates.contains { $0.uid == 0 }, "aucun processus root")
    }

    // Fonction de normalisation partagee (ronde de correction 1, Ruling 21) :
    // `parse` et `KillAction.reelle()` doivent produire le meme nom pour un
    // chemin a espaces et pour un chemin degenere. Deplacee depuis
    // `KillActionTests` (ronde de correction 2, Ruling G) : c'est une
    // fonction de `MonitorCore`, elle se teste ici, aux cotes de `parse` qui
    // l'utilise.
    func testNormalizedNameAvecUnCheminAEspaces() {
        XCTAssertEqual(
            ProcessSampler.normalizedName(
                from: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
            "Google Chrome")
    }

    func testNormalizedNameAvecUnCheminDegenere() {
        XCTAssertEqual(ProcessSampler.normalizedName(from: "/"), "/")
        XCTAssertEqual(ProcessSampler.normalizedName(from: "sans-slash"), "sans-slash")
    }

    // --- date de lancement d'un seul PID (Ruling 35) ---------------------
    //
    // `KillAction` a besoin de la date d'UN processus, jusqu'a deux fois par
    // arret. Passer par `startTimes()` lit toute la table du noyau (~800
    // enregistrements, plusieurs centaines de Ko) pour en retenir une seule
    // valeur. `KERN_PROC_PID` rend un seul `kinfo_proc` ; les deux doivent
    // rendre exactement la meme date, sans quoi la garde d'identite
    // refuserait tous les arrets.
    func testDateDeLancementDUnSeulPidEgaleCelleDeLaTableComplete() throws {
        let moi = getpid()
        let parLaTable = try XCTUnwrap(ProcessSampler.startTimes()[moi])
        let parLePid = try XCTUnwrap(ProcessSampler.startTime(pid: moi))
        XCTAssertEqual(parLePid.timeIntervalSince1970,
                       parLaTable.timeIntervalSince1970, accuracy: 0.000001)
    }

    // Un PID qui n'existe pas rend `nil`, jamais une date inventee : sur
    // macOS, sysctl repond alors avec succes et une taille nulle — le piege
    // exact qu'il faut refermer ici. 999999 depasse la borne par defaut de
    // `kern.maxproc` sur macOS.
    func testDateDeLancementDUnPidAbsentEstNulle() {
        XCTAssertNil(ProcessSampler.startTime(pid: 999_999))
    }
}
