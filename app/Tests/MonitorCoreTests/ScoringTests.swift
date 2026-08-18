import XCTest
@testable import MonitorCore

final class ScoringTests: XCTestCase {

    func testCalculDuScore() {
        // CPU% + 10 par Go resident
        XCTAssertEqual(Scoring.score(cpu: 40, memMB: 1024), 50, accuracy: 0.01)
        XCTAssertEqual(Scoring.score(cpu: 0, memMB: 0), 0, accuracy: 0.01)
    }

    func testDetectionDesCoupables() {
        XCTAssertTrue(Scoring.isGuilty(score: 60, cpu: 10, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 55, memMB: 100))
        XCTAssertTrue(Scoring.isGuilty(score: 10, cpu: 10, memMB: 3000))
        XCTAssertFalse(Scoring.isGuilty(score: 10, cpu: 10, memMB: 100))
    }

    // Arreter WindowServer deconnecte la session graphique ; kill -9 sur
    // launchd fait paniquer le noyau. Ce refus n'est pas negociable.
    func testProcessusProteges() {
        XCTAssertTrue(Scoring.isProtected(name: "WindowServer", pid: 235))
        XCTAssertTrue(Scoring.isProtected(name: "kernel_task", pid: 0))
        XCTAssertTrue(Scoring.isProtected(name: "launchd", pid: 1))
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 1),
                      "le PID 1 est protege quel que soit son nom")
        XCTAssertTrue(Scoring.isProtected(name: "nimporte", pid: 0))
        XCTAssertFalse(Scoring.isProtected(name: "Spotify", pid: 532))
    }

    // Ronde de correction 1 : la premiere liste protegee etait amputee par
    // rapport a is_protected() du script (monitor_mac.sh:46-69). Ce test
    // rejoue chaque nom exact de cette fonction shell et verifie que le
    // Swift le protege aussi — c'est precisement ce test manquant qui a
    // laisse passer l'omission.
    func testProcessusProtegesAlignesAvecLeScript() {
        // Noms exacts du case de is_protected() dans monitor_mac.sh,
        // hors les motifs mdworker*/mdsync* traites separement ci-dessous.
        let nomsDuScript = [
            "kernel_task", "launchd", "WindowServer", "loginwindow", "logind",
            "SystemUIServer",
            "mds", "mds_stores",
            "coreaudiod", "bluetoothd", "securityd", "opendirectoryd",
            "configd", "notifyd",
            "distnoted", "cfprefsd", "diskarbitrationd", "powerd", "hidd",
            "kextd", "nsurlsessiond",
            "Dock", "Finder", "Spotlight", "ControlCenter", "UserEventAgent",
            "runningboardd",
            "sudo", "bash", "zsh", "sh", "login", "Terminal", "iTerm2", "sshd",
        ]
        for nom in nomsDuScript {
            XCTAssertTrue(Scoring.isProtected(name: nom, pid: 4242),
                          "\(nom) est protege par le script mais pas par Swift")
        }
    }

    // mdworker* et mdsync* sont des motifs shell dans le script : le nom
    // exact varie (mdworker_shared, mdworker32, mdsync_de-quelquechose...).
    // mdworker_shared apres une reindexation Spotlight consomme couramment
    // plusieurs Go et ne doit pas apparaitre arretable dans l'interface.
    func testProcessusSpotlightProtegesParPrefixe() {
        XCTAssertTrue(Scoring.isProtected(name: "mdworker_shared", pid: 999))
        XCTAssertTrue(Scoring.isProtected(name: "mdworker32", pid: 999))
        XCTAssertTrue(Scoring.isProtected(name: "mdsync_agent", pid: 999))
        XCTAssertFalse(Scoring.isProtected(name: "md5sum", pid: 999),
                       "un nom qui ne commence pas par mdworker/mdsync ne doit pas matcher")
    }

    func testMachineSaine() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: "Normal", cycles: 100)),
            guiltyCount: 0, ncpu: 10)
        XCTAssertEqual(verdict, .sain)
        XCTAssertEqual(diags.map(\.code), ["all_clear"])
    }

    // Le cas de la nuit du 17 aout : bride par l'alimentation, pas par la
    // chaleur, sur une machine dont la batterie est declaree hors service.
    // ncpu: 16 reproduit la machine reelle (136 / 16 * 100 = 850%).
    func testBridageParAlimentation() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 94, user: 17, system: 77, idle: 6),
            load: LoadSample(m1: 136, m5: 100, m15: 80, percent: 850, trend: .enHausse),
            memory: MemorySample(usedMB: 22528, totalMB: 32768, wiredMB: 3400,
                                 compressedMB: 1800, percent: 68),
            swap: SwapSample(usedMB: 708, totalMB: 2048, percent: 34),
            throttle: ThrottleSample(speedLimit: 20, level: .critique,
                                     cause: .alimentation, powerSource: .batterie,
                                     battery: BatterySample(percent: 26,
                                                            condition: "Service Recommended",
                                                            cycles: 1577)),
            guiltyCount: 2, ncpu: 16)
        XCTAssertEqual(verdict, .surcharge)
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("throttle"))
        XCTAssertTrue(codes.contains("throttle_cause_power"))
        XCTAssertTrue(codes.contains("battery_service"))
        XCTAssertTrue(codes.contains("sys_dominant"),
                      "temps noyau 77% contre 17% utilisateur")
        XCTAssertTrue(codes.contains("load_saturated"))
        XCTAssertTrue(codes.contains("guilty_procs"))
        XCTAssertFalse(codes.contains("throttle_cause_heat"),
                       "aucune alerte thermique : la chaleur n'est pas la cause")
    }

    // Un verdict non vert doit toujours etre explique. C'est le defaut qui a
    // ete corrige dans le script : un palier montait la severite sans produire
    // le moindre diagnostic, et l'interface affichait un etat inexplique.
    func testTouteSeveriteEstExpliquee() {
        let cas: [(String, MemorySample)] = [
            ("mem 85%", MemorySample(usedMB: 27852, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 85)),
            ("mem 95%", MemorySample(usedMB: 31129, totalMB: 32768, wiredMB: 3000,
                                     compressedMB: 500, percent: 95)),
        ]
        for (label, mem) in cas {
            let (diags, verdict) = Scoring.analyze(
                cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
                load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
                memory: mem,
                swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                         powerSource: .secteur,
                                         battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
                guiltyCount: 0, ncpu: 8)
            if verdict != .sain {
                XCTAssertFalse(diags.isEmpty,
                               "\(label) : verdict \(verdict.rawValue) sans aucun diagnostic")
            }
        }
    }

    func testSeveriteMaximaleDonneLeVerdict() {
        let (diags, verdict) = Scoring.analyze(
            cpu: CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            swap: SwapSample(usedMB: 2000, totalMB: 2048, percent: 97),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            guiltyCount: 0, ncpu: 8)
        XCTAssertEqual(verdict.level, diags.map(\.severity).max() ?? 0)
    }

    // --- Bornes exactes -----------------------------------------------

    private func baseline(memory: MemorySample? = nil,
                          load: LoadSample? = nil,
                          swap: SwapSample? = nil,
                          cpu: CPUSample? = nil,
                          ncpu: Int = 8) -> (diagnostics: [Diagnostic], verdict: VerdictLabel) {
        Scoring.analyze(
            cpu: cpu ?? CPUSample(busy: 10, user: 8, system: 2, idle: 90),
            load: load ?? LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            memory: memory ?? MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                           compressedMB: 100, percent: 25),
            swap: swap ?? SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            guiltyCount: 0, ncpu: ncpu)
    }

    func testMemoirePileQuatreVingtPourcentDonneMemPressure() {
        let (diags, _) = baseline(memory: MemorySample(usedMB: 26214, totalMB: 32768,
                                                        wiredMB: 3000, compressedMB: 500, percent: 80))
        XCTAssertTrue(diags.map(\.code).contains("mem_pressure"))
        XCTAssertFalse(diags.map(\.code).contains("mem_critical"))
    }

    func testMemoirePileQuatreVingtDixPourcentDonneMemCritical() {
        let (diags, _) = baseline(memory: MemorySample(usedMB: 29491, totalMB: 32768,
                                                        wiredMB: 3000, compressedMB: 500, percent: 90))
        XCTAssertTrue(diags.map(\.code).contains("mem_critical"))
        XCTAssertFalse(diags.map(\.code).contains("mem_pressure"))
    }

    func testChargePileCentPourcentDonneLoadMax() {
        let (diags, _) = baseline(load: LoadSample(m1: 8, m5: 8, m15: 8, percent: 100, trend: .stable))
        XCTAssertTrue(diags.map(\.code).contains("load_max"))
        XCTAssertFalse(diags.map(\.code).contains("load_saturated"))
    }

    func testChargePileDeuxCentPourcentDonneLoadSaturated() {
        let (diags, _) = baseline(load: LoadSample(m1: 16, m5: 16, m15: 16, percent: 200, trend: .enHausse))
        XCTAssertTrue(diags.map(\.code).contains("load_saturated"))
        XCTAssertFalse(diags.map(\.code).contains("load_max"))
    }

    func testSwapPileCentVingtHuitMoNeDeclencheRien() {
        // Seuil strictement superieur (> 128), pas inclusif : a la borne
        // exacte, ni pression ni critique.
        let (diags, _) = baseline(swap: SwapSample(usedMB: 128, totalMB: 2048, percent: 6))
        let codes = diags.map(\.code)
        XCTAssertFalse(codes.contains("swap_pressure"))
        XCTAssertFalse(codes.contains("swap_critical"))
    }

    func testSwapPileMilleVingtQuatreMoDonneSwapPressurePasCritical() {
        // Seuil strictement superieur (> 1024), pas inclusif : a la borne
        // exacte, seulement la pression.
        let (diags, _) = baseline(swap: SwapSample(usedMB: 1024, totalMB: 2048, percent: 50))
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("swap_pressure"))
        XCTAssertFalse(codes.contains("swap_critical"))
    }

    // cpu.user == 0 : le cas d'une machine qui ne fait que se debattre, sans
    // aucun travail utilisateur mesure. C'est precisement ce que sys_dominant
    // doit attraper.
    func testSysDominantAvecUserZero() {
        let (diags, _) = baseline(cpu: CPUSample(busy: 45, user: 0, system: 45, idle: 55))
        XCTAssertTrue(diags.map(\.code).contains("sys_dominant"),
                      "system 45% > 40 et > 2x user (0) : doit declencher sys_dominant")
    }

    // --- Mesures absentes ---------------------------------------------

    private func mesureAbsente(memory: MemorySample?,
                               load: LoadSample?,
                               swap: SwapSample?,
                               guiltyCount: Int?,
                               throttle: ThrottleSample? = nil,
                               cpu: CPUSample? = CPUSample(busy: 10, user: 8,
                                                           system: 2, idle: 90))
        -> (diagnostics: [Diagnostic], verdict: VerdictLabel) {
        Scoring.analyze(
            cpu: cpu,
            load: load, memory: memory, swap: swap,
            throttle: throttle ?? ThrottleSample(
                speedLimit: 100, level: .normal, cause: .aucun,
                powerSource: .secteur,
                battery: BatterySample(percent: 90, condition: nil, cycles: nil)),
            guiltyCount: guiltyCount, ncpu: 8)
    }

    // Une mesure manquante ne doit jamais se lire comme une mesure rassurante.
    // Chaque `nil` porte son propre diagnostic, et aucun d'eux ne laisse le
    // verdict au vert franc.
    func testChaqueMesureAbsenteEstDite() {
        let cas: [(String, (diagnostics: [Diagnostic], verdict: VerdictLabel))] = [
            ("mem_unavailable", mesureAbsente(memory: nil,
                                              load: LoadSample(m1: 1, m5: 1, m15: 1,
                                                               percent: 10, trend: .stable),
                                              swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                                              guiltyCount: 0)),
            ("swap_unavailable", mesureAbsente(memory: MemorySample(usedMB: 8000, totalMB: 32768,
                                                                    wiredMB: 2000, compressedMB: 100,
                                                                    percent: 25),
                                               load: LoadSample(m1: 1, m5: 1, m15: 1,
                                                                percent: 10, trend: .stable),
                                               swap: nil, guiltyCount: 0)),
            ("load_unavailable", mesureAbsente(memory: MemorySample(usedMB: 8000, totalMB: 32768,
                                                                    wiredMB: 2000, compressedMB: 100,
                                                                    percent: 25),
                                               load: nil,
                                               swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                                               guiltyCount: 0)),
            ("procs_unavailable", mesureAbsente(memory: MemorySample(usedMB: 8000, totalMB: 32768,
                                                                      wiredMB: 2000, compressedMB: 100,
                                                                      percent: 25),
                                                load: LoadSample(m1: 1, m5: 1, m15: 1,
                                                                 percent: 10, trend: .stable),
                                                swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                                                guiltyCount: nil)),
        ]
        for (code, resultat) in cas {
            XCTAssertTrue(resultat.diagnostics.map(\.code).contains(code),
                          "mesure absente sans diagnostic : \(code)")
            XCTAssertNotEqual(resultat.verdict, .sain,
                              "\(code) : vert franc accorde a une machine qu'on n'a pas regardee")
            XCTAssertFalse(resultat.diagnostics.map(\.code).contains("all_clear"),
                           "\(code) : \"rien a signaler\" alors qu'une mesure manque")
        }
    }

    // L'occupation CPU etait le seul maillon de la chaine a coder un zero en
    // dur quand `host_statistics` ne repondait pas (revue finale, I4) : une
    // machine dont le CPU est illisible s'affichait a 0 % occupe, idle 100 %,
    // sans qu'aucun diagnostic ne le dise. C'est la definition meme d'une
    // machine saine, produite a partir d'une absence de mesure.
    func testCpuAbsentEstDit() {
        let (diags, verdict) = mesureAbsente(
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            guiltyCount: 0,
            cpu: nil)
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("cpu_unavailable"),
                      "occupation CPU absente sans diagnostic")
        XCTAssertNotEqual(verdict, .sain,
                          "vert franc accorde a un CPU qu'on n'a pas pu lire")
        XCTAssertFalse(codes.contains("all_clear"))
    }

    // `sys_dominant` compare deux composantes d'une mesure qui n'existe pas :
    // sans CPU, la regle ne peut pas se declencher — ni dans un sens ni dans
    // l'autre.
    func testSysDominantNeSeDeclenchePasSansCpu() {
        let (diags, _) = mesureAbsente(
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            guiltyCount: 0,
            cpu: nil)
        XCTAssertFalse(diags.map(\.code).contains("sys_dominant"))
    }

    // Le cas qui vide le diagnostic central de ce projet : si
    // IOPMCopyCPUPowerStatus disparait, `throttle`, `throttle_cause_*` et
    // `battery_service` s'effacent d'un coup. Sans phrase pour le dire, le
    // verdict passait au vert le jour ou le symbole disparait.
    func testBridageIllisibleNeDonneJamaisUnVertFranc() {
        let (diags, verdict) = mesureAbsente(
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            guiltyCount: 0,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)))
        XCTAssertTrue(diags.map(\.code).contains("throttle_unavailable"))
        XCTAssertNotEqual(verdict, .sain)
        XCTAssertFalse(diags.map(\.code).contains("all_clear"))
    }

    // Le chemin "bridage illisible" doit traverser exactement les memes regles
    // que le chemin normal : c'est la raison d'etre du helper `rest`. Un retour
    // anticipe qui sauterait la memoire ou la charge rendrait une cecite sur le
    // bridage aveugle a tout le reste.
    func testBridageIllisibleNEmpechePasLesAutresDiagnostics() {
        let (diags, verdict) = mesureAbsente(
            memory: MemorySample(usedMB: 31129, totalMB: 32768, wiredMB: 3000,
                                 compressedMB: 500, percent: 95),
            load: LoadSample(m1: 16, m5: 16, m15: 16, percent: 200, trend: .enHausse),
            swap: SwapSample(usedMB: 2000, totalMB: 2048, percent: 97),
            guiltyCount: 3,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)))
        let codes = diags.map(\.code)
        for attendu in ["throttle_unavailable", "mem_critical", "load_saturated",
                        "swap_critical", "guilty_procs"] {
            XCTAssertTrue(codes.contains(attendu), "diagnostic perdu : \(attendu)")
        }
        XCTAssertEqual(verdict, .surcharge)
    }

    // Un bridage constate dont la cause n'a pas pu etre lue : le bridage se
    // dit quand meme, et l'ignorance sur sa cause aussi. Sans cette branche,
    // un CPU a 20 % s'affichait sans la moindre explication.
    func testBridageSansCauseLisible() {
        let (diags, _) = mesureAbsente(
            memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                 compressedMB: 100, percent: 25),
            load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
            swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
            guiltyCount: 0,
            throttle: ThrottleSample(speedLimit: 20, level: .critique, cause: nil,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: 90, condition: nil,
                                                            cycles: nil)))
        let codes = diags.map(\.code)
        XCTAssertTrue(codes.contains("throttle"))
        XCTAssertTrue(codes.contains("throttle_cause_unavailable"))
        XCTAssertFalse(codes.contains("throttle_cause_heat"),
                       "une cause illisible n'est pas une cause thermique")
    }

    // Le vocabulaire des batteries degradees est partage entre la fonction qui
    // conclut `.alimentation` et celle qui l'explique. Deux listes divergentes
    // faisaient conclure a l'alimentation sans jamais dire pourquoi.
    func testChaqueLibelleDegradeProduitBatteryService() {
        for libelle in PowerMetrics.degradedBatteryConditions {
            let (diags, _) = mesureAbsente(
                memory: MemorySample(usedMB: 8000, totalMB: 32768, wiredMB: 2000,
                                     compressedMB: 100, percent: 25),
                load: LoadSample(m1: 1, m5: 1, m15: 1, percent: 10, trend: .stable),
                swap: SwapSample(usedMB: 0, totalMB: 2048, percent: 0),
                guiltyCount: 0,
                throttle: ThrottleSample(speedLimit: 20, level: .critique,
                                         cause: .alimentation, powerSource: .secteur,
                                         battery: BatterySample(percent: 90,
                                                                condition: libelle,
                                                                cycles: 1579)))
            XCTAssertTrue(diags.map(\.code).contains("battery_service"),
                          "\(libelle) conclut a l'alimentation sans l'expliquer")
        }
    }
}
