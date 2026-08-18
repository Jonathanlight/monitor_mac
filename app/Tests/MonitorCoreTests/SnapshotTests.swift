import XCTest
@testable import MonitorCore

final class SnapshotTests: XCTestCase {

    // Les libelles ne sont pas cosmetiques : ils sont le contrat partage avec
    // monitor_mac.sh --json, dont la sortie sert de reference de validation.
    func testLibellesDesEnumerations() {
        XCTAssertEqual(LoadTrend.enHausse.rawValue, "en hausse")
        XCTAssertEqual(LoadTrend.enBaisse.rawValue, "en baisse")
        XCTAssertEqual(LoadTrend.stable.rawValue, "stable")

        XCTAssertEqual(ThrottleLevel.normal.rawValue, "normal")
        XCTAssertEqual(ThrottleLevel.modere.rawValue, "modere")
        XCTAssertEqual(ThrottleLevel.eleve.rawValue, "eleve")
        XCTAssertEqual(ThrottleLevel.critique.rawValue, "critique")

        XCTAssertEqual(ThrottleCause.aucun.rawValue, "aucun")
        XCTAssertEqual(ThrottleCause.chaleur.rawValue, "chaleur")
        XCTAssertEqual(ThrottleCause.alimentation.rawValue, "alimentation")
        XCTAssertEqual(ThrottleCause.inconnue.rawValue, "inconnue")

        XCTAssertEqual(PowerSource.secteur.rawValue, "secteur")
        XCTAssertEqual(PowerSource.batterie.rawValue, "batterie")
        XCTAssertEqual(PowerSource.inconnue.rawValue, "inconnue")

        XCTAssertEqual(VerdictLabel.sain.rawValue, "SAIN")
        XCTAssertEqual(VerdictLabel.correct.rawValue, "CORRECT")
        XCTAssertEqual(VerdictLabel.tendu.rawValue, "TENDU")
        XCTAssertEqual(VerdictLabel.surcharge.rawValue, "SURCHARGE")
    }

    func testNiveauDuVerdict() {
        XCTAssertEqual(VerdictLabel.sain.level, 0)
        XCTAssertEqual(VerdictLabel.correct.level, 1)
        XCTAssertEqual(VerdictLabel.tendu.level, 2)
        XCTAssertEqual(VerdictLabel.surcharge.level, 3)
    }

    // Une absence de mesure doit survivre a l'encodage : nil, pas zero.
    func testCapteurAbsentResteNil() throws {
        let b = BatterySample(percent: nil, condition: nil, cycles: nil)
        let data = try JSONEncoder().encode(b)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertTrue(obj?["percent"] is NSNull || obj?["percent"] == nil)
    }

    private func exempleSnapshot() -> Snapshot {
        let t = Date()
        return Snapshot(
            timestamp: t,
            ncpu: 8,
            os: "14.5",
            arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: LoadSample(m1: 1.0, m5: 1.2, m15: 1.1, percent: 12, trend: .stable),
            memory: MemorySample(usedMB: 4096, totalMB: 16384, wiredMB: 1024,
                                 compressedMB: 512, percent: 25),
            swap: SwapSample(usedMB: 0, totalMB: 1024, percent: 0),
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: true, procsSampledAt: t,
            diagnostics: [], verdict: .sain)
    }

    // version, os et arch sont des proprietes de la machine (spec §4.1) : elles
    // doivent survivre a un aller-retour JSON comme n'importe quelle mesure.
    func testVersionOsArchSurviventAuRoundTrip() throws {
        let original = exempleSnapshot()
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertEqual(decoded.version, original.version)
        XCTAssertEqual(decoded.os, original.os)
        XCTAssertEqual(decoded.arch, original.arch)
    }

    // La seule valeur que le contrat autorise aujourd'hui est 1.
    func testVersionValautUnParDefaut() {
        XCTAssertEqual(exempleSnapshot().version, 1)
    }

    // --- Verdict : objet, pas chaine nue ------------------------------

    // Spec §4.1 : le verdict s'ecrit { "level": n, "label": "..." }. Encode en
    // chaine nue, `level` n'atteignait jamais le consommateur, qui devait le
    // re-deriver du libelle — deriver une donnee d'une chaine d'affichage,
    // ce que la spec §3 interdit.
    func testVerdictSEncodeEnObjetNiveauEtLibelle() throws {
        let data = try JSONEncoder().encode(exempleSnapshot())
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let verdict = try XCTUnwrap(obj["verdict"] as? [String: Any],
                                    "le verdict doit etre un objet, pas une chaine")
        XCTAssertEqual(verdict["label"] as? String, "SAIN")
        XCTAssertEqual(verdict["level"] as? Int, 0)
    }

    func testVerdictSurvitAuRoundTrip() throws {
        for cas in [VerdictLabel.sain, .correct, .tendu, .surcharge] {
            let data = try JSONEncoder().encode([cas])
            XCTAssertEqual(try JSONDecoder().decode([VerdictLabel].self, from: data), [cas])
        }
    }

    // Spec §4.3 : toute valeur imprevue fait echouer le decodage.
    func testVerdictInconnuRefuse() {
        let json = Data(#"[{"level":3,"label":"CATASTROPHE"}]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode([VerdictLabel].self, from: json))
    }

    // Un document qui annonce level 0 et libelle SURCHARGE porte deux verites
    // contradictoires ; en choisir une en silence serait pire que l'erreur.
    func testVerdictIncoherentRefuse() {
        let json = Data(#"[{"level":0,"label":"SURCHARGE"}]"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode([VerdictLabel].self, from: json))
    }

    // --- Mesures absentes ---------------------------------------------

    // Le round-trip d'un instantane dont tout ce qui peut manquer manque :
    // c'est le mode degrade complet, celui qu'aucun test n'exercait.
    func testInstantaneSansMesuresSurvitAuRoundTrip() throws {
        let degrade = Snapshot(
            timestamp: Date(), ncpu: 8, os: "14.5", arch: "arm64",
            cpu: nil, load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .inconnue,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: false, procsSampledAt: Date(),
            diagnostics: [Diagnostic(code: "throttle_unavailable", severity: 1,
                                     message: "Bridage CPU illisible.")],
            verdict: .correct)

        let data = try JSONEncoder().encode(degrade)
        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertNil(back.cpu)
        XCTAssertNil(back.load)
        XCTAssertNil(back.memory)
        XCTAssertNil(back.swap)
        XCTAssertNil(back.throttle.speedLimit)
        XCTAssertNil(back.throttle.level)
        XCTAssertNil(back.throttle.cause)
        XCTAssertFalse(back.procsAvailable,
                       "une liste vide seule ne distingue pas ps muet d'une machine calme")
        XCTAssertEqual(back.verdict, .correct)
    }

    // Le document produit doit etre celui de la spec 4.1, cle pour cle : c'est
    // le meme schema que monitor_mac.sh --json, et l'historique du jalon 3
    // l'ecrira tel quel sur disque.
    func testEncodageAuSchemaDeLaSpec() throws {
        let data = try JSONEncoder().encode(exempleSnapshot())
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Set(obj.keys), [
            "version", "timestamp", "host", "cpu", "load", "mem", "swap",
            "throttle", "sensors", "verdict", "procs", "diagnostics",
            "procs_available", "procs_sampled_at", "procs_failed",
        ])

        let host = try XCTUnwrap(obj["host"] as? [String: Any])
        XCTAssertEqual(host["ncpu"] as? Int, 8)
        XCTAssertEqual(host["mem_total_mb"] as? Int, 16384)
        XCTAssertEqual(host["os"] as? String, "14.5")
        XCTAssertEqual(host["arch"] as? String, "arm64")

        let cpu = try XCTUnwrap(obj["cpu"] as? [String: Any])
        XCTAssertEqual(Set(cpu.keys), ["busy", "usr", "sys", "idle"])

        let mem = try XCTUnwrap(obj["mem"] as? [String: Any])
        XCTAssertEqual(mem["used_mb"] as? Int, 4096)
        XCTAssertEqual(mem["compressed_mb"] as? Int, 512)

        let throttle = try XCTUnwrap(obj["throttle"] as? [String: Any])
        XCTAssertEqual(throttle["speed_limit"] as? Int, 100)
        XCTAssertEqual(throttle["power_source"] as? String, "secteur")

        let sensors = try XCTUnwrap(obj["sensors"] as? [String: Any])
        XCTAssertEqual(sensors["available"] as? Bool, false)
        XCTAssertTrue(sensors["temp_c"] is NSNull,
                      "un capteur absent s'ecrit null, pas une cle manquante")
    }

    // Une mesure absente s'ecrit null explicitement. JSONEncoder omet les cles
    // nulles par defaut ; le script, lui, ecrit null. Deux representations de
    // la meme absence obligeraient le lecteur a tester les deux formes.
    func testLesAbsencesSEcriventNull() throws {
        let degrade = Snapshot(
            timestamp: Date(), ncpu: 8, os: "14.5", arch: "arm64",
            cpu: nil, load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .inconnue,
                                     battery: BatterySample(percent: nil,
                                                            condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: false, procsSampledAt: Date(),
            diagnostics: [], verdict: .correct)

        let data = try JSONEncoder().encode(degrade)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertTrue(obj["load"] is NSNull)
        XCTAssertTrue(obj["mem"] is NSNull)
        XCTAssertTrue(obj["swap"] is NSNull)
        XCTAssertTrue(obj["cpu"] is NSNull,
                      "une occupation CPU illisible s'ecrit null, jamais 0/100")

        let host = try XCTUnwrap(obj["host"] as? [String: Any])
        XCTAssertTrue(host["mem_total_mb"] is NSNull,
                      "memoire illisible : la taille totale l'est aussi")

        let throttle = try XCTUnwrap(obj["throttle"] as? [String: Any])
        XCTAssertTrue(throttle["speed_limit"] is NSNull)
        XCTAssertTrue(throttle["level"] is NSNull)
        XCTAssertTrue(throttle["cause"] is NSNull)
    }

    // --- Cardinalite : le modele porte tout, le document porte dix ------

    // Revue finale (I2). Le modele en memoire porte les ~780 processus de la
    // machine, parce que la vue doit pouvoir trier par memoire honnetement
    // (spec 16.2) ; le document, lui, est celui de la spec 4.1 et de
    // monitor_mac.sh, ou `procs` est le top-10 par score (spec 16.1). Les deux
    // exigences sont tenues, chacune sur son terrain — mais elles n'ont
    // volontairement pas la meme cardinalite, et c'est ce qui doit rester vrai.
    func testProcsNEncodeQueLeTopDix() throws {
        let t = Date()
        let liste: [ProcessSample] = (0..<25).map { (i: Int) -> ProcessSample in
            let score = Double(100 - i)
            return ProcessSample(pid: Int32(1000 + i), name: "p\(i)",
                                 cpu: score, memMB: 100, score: score,
                                 guilty: false, isProtected: false, isOwned: true)
        }
        let snap = Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: 100, level: .normal, cause: .aucun,
                                     powerSource: .secteur,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: liste, procsAvailable: true, procsSampledAt: t,
            diagnostics: [], verdict: .sain)

        XCTAssertEqual(snap.processes.count, 25,
                       "le modele en memoire garde la liste complete")

        let data = try JSONEncoder().encode(snap)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let procs = try XCTUnwrap(obj["procs"] as? [[String: Any]])
        XCTAssertEqual(procs.count, Scoring.rankingSize,
                       "le document doit porter le top-10, comme monitor_mac.sh")
        XCTAssertEqual(procs.first?["pid"] as? Int, 1000,
                       "la liste est deja triee par score decroissant : "
                       + "la troncature garde bien la tete")
    }

    // --- Date de la liste : trois etats, dont "jamais mesuree" ---------

    // Revue finale (C1) : `nil` veut dire jamais mesuree, et doit s'ecrire null
    // comme toute autre absence — pas se transformer en "il y a 0 s" a la
    // relecture.
    func testDateDeListeJamaisMesureeSEcritNullEtSeRelitNulle() throws {
        let t = Date()
        let jamais = Snapshot(
            timestamp: t, ncpu: 8, os: "14.5", arch: "arm64",
            cpu: CPUSample(busy: 12.0, user: 8.0, system: 4.0, idle: 88.0),
            load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .inconnue,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: false, procsSampledAt: nil,
            diagnostics: [], verdict: .correct)

        let data = try JSONEncoder().encode(jamais)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(obj["procs_sampled_at"] is NSNull,
                      "jamais mesuree s'ecrit null, pas une cle absente")

        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertNil(back.procsSampledAt,
                     "une liste jamais mesuree est revenue datee")
    }

    // Re-revue de la vague : le quatrieme etat de la liste voyage dans le
    // document comme les trois autres. Sans lui, un instantane relu ne pouvait
    // pas distinguer "on attend la premiere mesure" de "ps est mort depuis le
    // lancement" — et l'historique du jalon 3 relira exactement ces documents.
    func testLEchecDeLaListeSurvitAuRoundTrip() throws {
        let mort = Snapshot(
            timestamp: Date(), ncpu: 8, os: "14.5", arch: "arm64",
            cpu: nil, load: nil, memory: nil, swap: nil,
            throttle: ThrottleSample(speedLimit: nil, level: nil, cause: nil,
                                     powerSource: .inconnue,
                                     battery: BatterySample(percent: nil, condition: nil,
                                                            cycles: nil)),
            processes: [], procsAvailable: false, procsSampledAt: nil,
            procsFailed: true,
            diagnostics: [], verdict: .correct)

        let data = try JSONEncoder().encode(mort)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["procs_failed"] as? Bool, true)

        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertTrue(back.procsFailed)
        XCTAssertNil(back.procsSampledAt,
                     "les deux moities du quatrieme etat doivent survivre ensemble")
    }

    // Le document du script, lui, n'a pas cette cle : sa liste est prise au
    // meme instant que le reste. La cle absente et la cle nulle ne veulent donc
    // pas dire la meme chose, et le decodage doit les distinguer.
    func testDateDeListeAbsenteDuDocumentVautLeTimestamp() throws {
        let json = """
        {"version":1,"timestamp":1000,"host":{"ncpu":8,"mem_total_mb":16384,
         "os":"14.5","arch":"arm64"},
         "cpu":{"busy":1,"usr":1,"sys":0,"idle":99},"load":null,"mem":null,
         "swap":null,
         "throttle":{"speed_limit":null,"level":null,"cause":null,
                     "power_source":"secteur",
                     "battery":{"pct":null,"condition":null,"cycles":null}},
         "sensors":{"temp_c":null,"fan_rpm":null,"power_w":null,"available":false},
         "verdict":{"level":0,"label":"SAIN"},"procs":[],"diagnostics":[]}
        """
        let back = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        XCTAssertEqual(back.procsSampledAt, back.timestamp)
        XCTAssertFalse(back.procsFailed,
                       "cle absente : defaut honnete, le script n'a pas cette notion")
    }

    // L'aller-retour reste vrai apres le changement de schema : ce qui est
    // ecrit doit pouvoir etre relu, sinon l'historique du jalon 3 est un
    // fichier mort.
    func testRoundTripAuNouveauSchema() throws {
        let original = exempleSnapshot()
        let data = try JSONEncoder().encode(original)
        let back = try JSONDecoder().decode(Snapshot.self, from: data)
        XCTAssertEqual(back.ncpu, original.ncpu)
        XCTAssertEqual(back.os, original.os)
        XCTAssertEqual(back.verdict, original.verdict)
        XCTAssertEqual(back.memory?.totalMB, original.memory?.totalMB)
        XCTAssertEqual(back.sensors.available, original.sensors.available)
        XCTAssertEqual(back.procsAvailable, original.procsAvailable)
    }

    // --- started_at : ronde de correction 2, Ruling G -------------------
    //
    // C'etait le seul champ optionnel de ce fichier a n'avoir aucun test.
    // Absent, il doit s'ecrire null comme toutes les autres mesures
    // optionnelles de ce fichier (testLesAbsencesSEcriventNull couvre les
    // champs de premier niveau ; celui-ci vit dans une entree de `procs`).
    func testStartedAtAbsentSEcritNull() throws {
        let p = ProcessSample(pid: 1, name: "x", cpu: 0, memMB: 0, score: 0,
                              guilty: false, isProtected: false, isOwned: true)
        let data = try JSONEncoder().encode(p)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(obj["started_at"] is NSNull)
    }

    // Ruling F : `started_at` s'ecrit en secondes decimales depuis l'epoque,
    // pas en `Date` directement, precisement pour ne jamais dependre de la
    // strategie de date de l'encodeur appelant.
    func testStartedAtPresentSEncodeEnSecondesDepuisLEpoque() throws {
        let date = Date(timeIntervalSince1970: 12_345.6789)
        let p = ProcessSample(pid: 1, name: "x", cpu: 0, memMB: 0, score: 0,
                              guilty: false, isProtected: false, isOwned: true,
                              startedAt: date)
        let data = try JSONEncoder().encode(p)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        let secondes = try XCTUnwrap(obj["started_at"] as? Double)
        XCTAssertEqual(secondes, date.timeIntervalSince1970, accuracy: 0.0001)
    }

    // Le test qui aurait echoue avant Ruling F : `KillAction` compare cette
    // date a la microseconde pres, mais `.iso8601` (la strategie utilisee
    // ailleurs dans ce projet, cf. ConcordanceTests) n'ecrit aucune fraction
    // de seconde. Si `started_at` empruntait la strategie de l'appelant
    // comme les autres dates du contrat, ce round-trip perdrait assez de
    // precision pour que toute comparaison ulterieure echoue
    // systematiquement — transformant la garde de Ruling 20 en refus
    // permanent, en silence.
    func testStartedAtSurvitAuRoundTripMalgreUneStrategieDeDateISO8601() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000.123456)
        let p = ProcessSample(pid: 1, name: "x", cpu: 0, memMB: 0, score: 0,
                              guilty: false, isProtected: false, isOwned: true,
                              startedAt: date)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(p)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ProcessSample.self, from: data)
        XCTAssertEqual(decoded.startedAt?.timeIntervalSince1970 ?? -1,
                       date.timeIntervalSince1970, accuracy: 0.0001,
                       "started_at doit survivre a une strategie de date qui tronque a la seconde")
    }

    // --- owned : Ruling 33 ----------------------------------------------
    //
    // `owned` est propre au moteur natif — `monitor_mac.sh` ne l'emet pas, et
    // `ConcordanceTests` le declare explicitement ainsi. Decode en dur, cette
    // cle faisait echouer le decodage de TOUT document du script, et de toute
    // ligne d'historique ecrite avant cette branche. `ConcordanceTests` ne
    // pouvait pas le voir : il compare des documents sans jamais les decoder.
    //
    // Le defaut est `false` — pas de bouton d'arret — jamais `true` : un champ
    // absent se lit « ne vous appartient pas », qui est le cote prudent.
    func testOwnedAbsentSeDecodeEnNonPossede() throws {
        let json = """
        {"pid":42,"name":"x","cpu":1.5,"mem_mb":10,"power":null,"score":2,
         "guilty":false,"protected":false}
        """
        let p = try JSONDecoder().decode(ProcessSample.self, from: Data(json.utf8))
        XCTAssertFalse(p.isOwned, "un champ absent ne doit jamais valoir « a vous »")
        XCTAssertNil(p.startedAt)
    }

    // Le cas reel : un document complet produit par le script, dont les
    // entrees de `procs` n'ont ni `owned` ni `started_at`.
    func testDocumentDuScriptSansOwnedSeDecode() throws {
        let json = """
        {"version":1,"timestamp":1000,"host":{"ncpu":8,"mem_total_mb":16384,
         "os":"14.5","arch":"arm64"},
         "cpu":{"busy":1,"usr":1,"sys":0,"idle":99},"load":null,"mem":null,
         "swap":null,
         "throttle":{"speed_limit":null,"level":null,"cause":null,
                     "power_source":"secteur",
                     "battery":{"pct":null,"condition":null,"cycles":null}},
         "sensors":{"temp_c":null,"fan_rpm":null,"power_w":null,"available":false},
         "verdict":{"level":0,"label":"SAIN"},
         "procs":[{"pid":42,"name":"x","cpu":1.5,"mem_mb":10,"power":null,
                   "score":2,"guilty":false,"protected":false}],
         "diagnostics":[]}
        """
        let back = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        XCTAssertEqual(back.processes.count, 1)
        XCTAssertFalse(back.processes[0].isOwned)
    }
}
