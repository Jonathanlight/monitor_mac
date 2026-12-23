import XCTest
@testable import MonitorCore

/// Les deux moteurs, cote a cote, sur la meme machine.
///
/// Ce test est celui qui manquait. Le moteur natif a passe six revues par
/// tache et 55 tests en concluant `chaleur` la ou le script conclut
/// `alimentation` : il lisait `ProcessInfo.thermalState`, que macOS derive en
/// partie du bridage lui-meme, donc tout bridage devenait de la chaleur. Aucun
/// test unitaire ne pouvait le voir, parce que chacun des deux moteurs etait
/// coherent avec lui-meme. Seule la comparaison des deux sorties le montre.
///
/// Il coute cher — le script met 35 a 45 secondes la ou le moteur natif met
/// 300 ms, et c'est precisement la raison d'etre du portage. Ce cout est
/// assume : ce test est le seul filet qui protege l'accord entre l'outil
/// eprouve et son remplacant.
///
/// Ce qui est compare, et ce qui ne l'est pas : seules les grandeurs que les
/// deux moteurs doivent lire identiquement. Le verdict et le classement des
/// processus divergent par conception (le script pondere le score par
/// l'impact energetique de `top`, inaccessible a `ps` — cf. Ruling 5), et
/// ne sont donc pas assertes.
final class ConcordanceTests: XCTestCase {

    private var scriptPath: String {
        // .../app/Tests/MonitorCoreTests/ConcordanceTests.swift -> racine
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // MonitorCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // app
            .deletingLastPathComponent()   // racine du depot
            .appendingPathComponent("monitor_mac.sh")
            .path
    }

    private func sortieDuScript() throws -> [String: Any] {
        guard FileManager.default.isExecutableFile(atPath: scriptPath) else {
            throw XCTSkip("monitor_mac.sh introuvable ou non executable : \(scriptPath)")
        }
        // Borne large : le script met 35 a 45 s sur cette machine bridee a
        // 20 %, et davantage sous charge.
        guard let data = GuardedProcess.run(executable: scriptPath,
                                            arguments: ["--json", "--no-sudo"],
                                            softTimeout: 180, hardTimeout: 185)
        else { throw XCTSkip("monitor_mac.sh n'a pas rendu de JSON dans les temps") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw XCTSkip("sortie de monitor_mac.sh illisible") }
        return obj
    }

    /// Une lecture native complete : deux passages de `refreshProcesses()`
    /// espaces de 0.5 s (le premier est un amorcage sans mesure, par
    /// construction — voir `ProcessSampler.sample()`), puis `snapshot()`.
    /// Meme sequence que l'ancien corps inline des deux tests, extraite pour
    /// pouvoir l'appeler deux fois (avant et apres le script) dans
    /// `testLesDeuxMoteursConcluentPareil`.
    private func lireNatif(_ source: NativeSource) throws -> Snapshot {
        try source.refreshProcesses()
        _ = try source.snapshot()
        Thread.sleep(forTimeInterval: 0.5)
        try source.refreshProcesses()
        return try source.snapshot()
    }

    /// Les trois grandeurs de bridage qui doivent concorder entre les deux
    /// moteurs, comparees comme un tout : melanger la cause d'une lecture
    /// avec la source d'alimentation d'une autre validerait un etat que la
    /// machine n'a jamais reellement eu.
    private struct TripletDeBridage: Equatable, CustomStringConvertible {
        let cause: String
        let powerSource: String
        let bride: Bool

        var description: String {
            "cause=\(cause) power_source=\(powerSource) bride=\(bride)"
        }
    }

    /// `nil` si `IOPMCopyCPUPowerStatus` n'a rien rendu a cette lecture :
    /// une mesure absente, jamais une mesure a comparer de force (revue
    /// coordinateur, point 2 — symetrique du `XCTSkip` deja applique cote
    /// script).
    ///
    /// Ce saut (et celui, symetrique, sur `memory` dans
    /// `testLesDeuxMoteursConcluentPareil`) n'ouvre pas de trou : la
    /// disponibilite de ces memes mesures sur `NativeSource` est gardee
    /// durement ailleurs, par `XCTUnwrap` sans skip, dans
    /// `NativeSourceTests.testInstantaneComplet` (memoire, speedLimit) et
    /// `NativeSourceTests.testCauseDuBridageDetermineeSurMachineBridee`
    /// (cause, quand la machine est bridee). Si `NativeSource` cessait un
    /// jour de les mesurer, ces tests-la rougiraient sans skip possible.
    /// Cette garantie ne vaut que tant que ces tests existent : la
    /// supprimer ouvrirait le trou sans que rien ici ne le signale (revue
    /// coordinateur, point 4).
    private func tripletDeBridage(_ snap: Snapshot) -> TripletDeBridage? {
        guard let limit = snap.throttle.speedLimit,
              let cause = snap.throttle.cause else { return nil }
        return TripletDeBridage(cause: cause.rawValue,
                                powerSource: snap.throttle.powerSource.rawValue,
                                bride: limit < 100)
    }

    func testLesDeuxMoteursConcluentPareil() throws {
        // Lecture native juste AVANT le script, et une autre juste APRES :
        // le script met 35 a 45 s a repondre, et le bridage peut demarrer ou
        // s'arreter pendant ce temps. Une seule lecture, prise d'un seul
        // cote, ferait tomber le test sur un changement d'etat reel de la
        // machine, jamais sur un desaccord entre les deux moteurs. On
        // accepte la concordance de L'UNE des deux lectures avec le script —
        // en triplet coherent (cause + source d'alimentation + franchissement
        // du seuil), jamais en melangeant un champ d'avant avec un champ
        // d'apres : un melange pourrait valider une combinaison que la
        // machine n'a jamais reellement eue (revue coordinateur, 2026-08-18).
        let source = NativeSource()
        let avant = try lireNatif(source)
        let script = try sortieDuScript()
        let apres = try lireNatif(source)

        // --- Proprietes de la machine : identiques ou le portage est faux ---
        // Statiques (ncpu/os/arch ne varient jamais ; la memoire totale non
        // plus) : la lecture d'apres suffit, avec repli sur celle d'avant si
        // la memoire y est absente.

        let host = try XCTUnwrap(script["host"] as? [String: Any])
        XCTAssertEqual(host["ncpu"] as? Int, apres.ncpu)
        XCTAssertEqual(host["arch"] as? String, apres.arch)
        XCTAssertEqual(host["os"] as? String, apres.os)

        let mem = try XCTUnwrap(script["mem"] as? [String: Any])
        // Une memoire absente des DEUX lectures natives est une mesure qui
        // manque, pas un desaccord : symetrique du XCTSkip deja applique
        // cote script dans sortieDuScript() (revue coordinateur, point 2).
        guard let natifMemoire = apres.memory ?? avant.memory else {
            throw XCTSkip("memoire indisponible sur les deux lectures natives")
        }
        XCTAssertEqual(mem["total_mb"] as? Int, natifMemoire.totalMB,
                       "les deux moteurs ne voient pas la meme machine")

        // --- Bridage : le coeur du sujet ---

        let throttle = try XCTUnwrap(script["throttle"] as? [String: Any])
        let scriptLimit = try XCTUnwrap(throttle["speed_limit"] as? Int)
        let scriptTriplet = TripletDeBridage(
            cause: try XCTUnwrap(throttle["cause"] as? String),
            powerSource: try XCTUnwrap(throttle["power_source"] as? String),
            bride: scriptLimit < 100)

        // Chaque lecture native donne un triplet, ou rien si
        // IOPMCopyCPUPowerStatus n'a rien rendu ce coup-ci : une mesure
        // absente est un saut, pas un echec (revue coordinateur, point 2 —
        // meme raisonnement que la memoire ci-dessus).
        let tripletAvant = tripletDeBridage(avant)
        let tripletApres = tripletDeBridage(apres)
        guard tripletAvant != nil || tripletApres != nil else {
            throw XCTSkip("IOPMCopyCPUPowerStatus muet sur les deux lectures natives")
        }
        let accord = [tripletAvant, tripletApres].contains { $0 == scriptTriplet }
        XCTAssertTrue(accord,
                      "ni la lecture native d'avant (\(String(describing: tripletAvant))) "
                      + "ni celle d'apres (\(String(describing: tripletApres))) ne "
                      + "concordent avec le script (\(scriptTriplet)) : un moteur voit "
                      + "un bridage que l'autre ne voit pas")

        // Le niveau n'est compare que quand une lecture a mesure EXACTEMENT
        // le meme pourcentage que le script : sinon la comparaison ne
        // voudrait rien dire (le niveau depend du pourcentage). Les deux
        // lectures sont candidates, pas seulement celle d'apres.
        for lecture in [avant, apres] {
            if let limit = lecture.throttle.speedLimit, limit == scriptLimit,
               let level = lecture.throttle.level {
                XCTAssertEqual(throttle["level"] as? String, level.rawValue,
                               "le niveau de bridage diverge alors que les deux "
                               + "moteurs ont mesure le meme pourcentage")
            }
        }

        // Le reste des assertions (diagnostics, severites, batterie) ne
        // porte pas sur une grandeur qui bouge seule pendant les 35-45 s du
        // script : la lecture d'apres suffit, comme avant cette ronde.
        let natif = apres

        // --- Batterie : meme etat materiel, meme lecture ---

        let batterie = try XCTUnwrap(throttle["battery"] as? [String: Any])
        XCTAssertEqual(batterie["condition"] as? String, natif.throttle.battery.condition,
                       "la sante batterie diverge entre les deux lecteurs de system_profiler")
        XCTAssertEqual(batterie["cycles"] as? Int, natif.throttle.battery.cycles)

        // --- Diagnostics : meme vocabulaire de codes ---

        // Les deux moteurs n'emettent pas forcement les memes diagnostics au
        // meme instant (charge et memoire bougent). Mais tout code emis par le
        // moteur natif doit exister dans le vocabulaire du script, sinon
        // l'interface afficherait un code que l'outil de reference ignore.
        let codesDuScript = Set(
            (script["diagnostics"] as? [[String: Any]] ?? [])
                .compactMap { $0["code"] as? String })
        let codesDAbsence: Set<String> = [
            // Propres au moteur natif : le script n'a pas de notion de mesure
            // absente, il ecrit zero (c'est un des defauts que ce portage
            // corrige).
            "throttle_unavailable", "throttle_cause_unavailable",
            "mem_unavailable", "swap_unavailable", "load_unavailable",
            "procs_unavailable", "cpu_unavailable",
        ]
        let vocabulaireConnu: Set<String> = [
            "throttle", "throttle_cause_heat", "throttle_cause_power",
            "throttle_cause_unknown", "battery_service",
            "swap_pressure", "swap_critical", "mem_pressure", "mem_critical",
            "load_max", "load_saturated", "sys_dominant", "guilty_procs",
            "all_clear",
        ]
        for code in natif.diagnostics.map(\.code) where !codesDAbsence.contains(code) {
            XCTAssertTrue(vocabulaireConnu.contains(code),
                          "code inconnu du script : \(code)")
        }

        // Si le script constate un bridage d'origine electrique, le moteur
        // natif doit le constater aussi — c'est exactement le diagnostic que
        // C1 faisait disparaitre.
        if codesDuScript.contains("battery_service") {
            XCTAssertTrue(natif.diagnostics.contains { $0.code == "battery_service" },
                          "le script signale une batterie hors service, pas le moteur natif")
        }

        // --- Severites : la meme echelle des deux cotes -------------------
        //
        // Les deux moteurs n'emettent pas forcement les memes diagnostics au
        // meme instant, mais ceux qu'ils emettent tous les deux doivent porter
        // la meme gravite. Une echelle qui diverge, c'est la meme machine
        // annoncee verte par un outil et rouge par l'autre.
        var severitesDuScript: [String: Int] = [:]
        for d in script["diagnostics"] as? [[String: Any]] ?? [] {
            guard let code = d["code"] as? String,
                  let severity = d["severity"] as? Int else { continue }
            severitesDuScript[code] = severity
        }
        for d in natif.diagnostics {
            guard let attendue = severitesDuScript[d.code] else { continue }
            XCTAssertEqual(d.severity, attendue,
                           "\(d.code) : severite \(d.severity) cote natif "
                           + "contre \(attendue) cote script")
        }

        // Le verdict lui-meme n'est pas asserte : les deux moteurs classent
        // les processus differemment (le script pondere par l'impact
        // energetique de `top`, inaccessible a `ps` — Ruling 5), donc
        // `guilty_procs` peut apparaitre d'un cote seulement. Ce qui est
        // verrouille ci-dessus, c'est que le verdict se derive de la meme
        // echelle des deux cotes ; le reste est une divergence de mesure,
        // pas de jugement.
    }

    // Les deux moteurs emettent le meme schema (spec 16.1) : leurs documents
    // doivent avoir exactement la meme forme, aux deux cles supplementaires du
    // moteur natif pres. Un champ renomme d'un cote se voit ici, pas six mois
    // plus tard dans l'application.
    func testLesDeuxDocumentsOntLaMemeForme() throws {
        let script = try sortieDuScript()

        let source = NativeSource()
        let natif = try lireNatif(source)

        // `ps` est borne a 5 s (softTimeout) ; le script, lui, vient de
        // charger la machine pendant 35 a 45 s. Un `ps` qui deborde cette
        // fenetre echoue en silence cote `refreshProcesses()` (qui n'a rien
        // a lever, voir sa documentation) : la liste native reste vide,
        // `procsAvailable` bascule a faux, et les assertions de cardinalite
        // ci-dessous tomberaient d'un coup pour une raison d'environnement,
        // pas de desaccord entre les deux moteurs. On saute explicitement
        // plutot que de laisser cette absence se lire comme un echec (revue
        // coordinateur, point 3).
        guard natif.procsAvailable else {
            throw XCTSkip("ps n'a pas produit de mesure de processus dans les "
                         + "temps (borne a 5 s, machine chargee par le script "
                         + "qui vient de tourner)")
        }

        let encodeur = JSONEncoder()
        encodeur.dateEncodingStrategy = .iso8601
        let data = try encodeur.encode(natif)
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])

        let supplements: Set<String> = ["procs_available", "procs_sampled_at",
                                       "procs_failed"]
        XCTAssertEqual(Set(obj.keys).subtracting(supplements),
                       Set(script.keys),
                       "les deux documents n'ont pas les memes cles de premier niveau")

        for bloc in ["host", "cpu", "mem", "swap", "throttle", "sensors", "verdict"] {
            guard let cote = script[bloc] as? [String: Any] else { continue }
            let natif = try XCTUnwrap(obj[bloc] as? [String: Any],
                                      "bloc \(bloc) absent du document natif")
            XCTAssertEqual(Set(natif.keys), Set(cote.keys),
                           "le bloc \(bloc) n'a pas les memes cles des deux cotes")
        }

        // Cardinalite, et pas seulement jeux de cles (revue finale, I2). C'est
        // ce trou qui a laisse passer la divergence : le moteur natif ecrivait
        // ses 780 processus dans `procs` la ou le script en ecrit dix, et ce
        // test, qui ne comparait que des noms de cles, ne pouvait pas le voir.
        // Deux documents interchangeables ne le sont pas si l'un porte
        // soixante-dix-huit fois plus de lignes que l'autre.
        let procsScript = try XCTUnwrap(script["procs"] as? [[String: Any]])
        let procsNatif = try XCTUnwrap(obj["procs"] as? [[String: Any]])
        XCTAssertEqual(procsNatif.count, procsScript.count,
                       "les deux documents ne portent pas le meme nombre de "
                       + "processus : natif \(procsNatif.count), "
                       + "script \(procsScript.count)")
        XCTAssertEqual(procsNatif.count, Scoring.rankingSize,
                       "procs doit porter exactement le top-10 (spec 4.1)")
        XCTAssertGreaterThan(natif.processes.count, Scoring.rankingSize,
                             "le modele en memoire, lui, doit garder la liste "
                             + "complete : c'est ce qui rend le tri par memoire "
                             + "honnete (spec 16.2)")

        if let procScript = procsScript.first, let procNatif = procsNatif.first {
            // `owned` et `started_at` sont propres au moteur natif, comme
            // `procs_available` / `procs_sampled_at` / `procs_failed` au
            // premier niveau (`supplements` plus haut) : le script n'a ni
            // notion d'uid (donc pas de propriete du processus) ni acces a
            // `sysctl(KERN_PROC_ALL)` depuis le shell pour dater un
            // lancement (ronde de correction 1, Ruling 20).
            let procSupplements: Set<String> = ["owned", "started_at"]
            XCTAssertEqual(Set(procNatif.keys).subtracting(procSupplements),
                           Set(procScript.keys),
                           "une entree de procs n'a pas les memes cles")
        }
    }
}
