import Foundation

public enum Scoring {

    // Seuils calibres pour designer ce qui vaut la peine d'etre arrete, pas
    // pour compter les processus actifs.
    public static let thresholdScore = 50.0
    public static let thresholdCPU = 50.0
    public static let thresholdMemMB = 2048

    /// Taille du classement retenu, alignee sur `TOP_N` de monitor_mac.sh
    /// (monitor_mac.sh:22).
    ///
    /// Le script ne juge que ce qu'il classe : `collect_top` trie puis
    /// `head -n "$TOP_N"`, et les trois lecteurs du fichier resultant —
    /// `count_guilty`, `render_procs`, `emit_json` — lisent tous les memes dix
    /// lignes. Un processus qui n'entre pas dans le classement n'existe pour
    /// aucun d'eux.
    ///
    /// Le moteur natif, lui, evaluait la culpabilite sur les 782 processus de
    /// la machine. Trois onglets Chrome a 2,5 Go et 0 % de CPU restent sous la
    /// barre du top-10 du script (verdict SAIN) mais franchissent
    /// `thresholdMemMB` cote natif (`guilty_procs`, verdict TENDU) : deux
    /// jugements opposes sur la meme machine.
    ///
    /// Note pour l'arbitrage demande par la revue : le moteur natif voit plus
    /// juste — 7,5 Go immobilises par trois onglets sont un vrai probleme, que
    /// le script rate parce qu'il ne regarde que dix lignes. Mais la
    /// consequence pratique du choix natif est qu'un `guilty_procs` peut
    /// nommer un coupable qu'aucune liste affichee ne montre, ce qui est un
    /// diagnostic inverifiable pour l'utilisateur. L'alignement est donc fait
    /// comme demande, et le desaccord est verse au rapport.
    public static let rankingSize = 10

    /// Severite d'une mesure absente. Ni 0 — qui laisserait le verdict a
    /// `SAIN`, c'est-a-dire un vert accorde a une machine qu'on n'a pas
    /// regardee — ni 2, qui mettrait une cecite ponctuelle au niveau d'une
    /// surcharge reelle et userait l'alarme. A 1, le verdict quitte le vert
    /// franc, le bandeau porte une phrase qui nomme la mesure manquante, et
    /// aucune regle d'alerte calibree sur `severity >= 2` ne se declenche.
    public static let severityUnavailable = 1

    /// Processus dont l'arret casse la session ou le systeme. `kill -9` sur
    /// WindowServer deconnecte la session graphique immediatement ; sur launchd
    /// (PID 1) le noyau panique. Ce refus est un refus dur.
    ///
    /// Alignee terme a terme sur `is_protected()` de monitor_mac.sh (les deux
    /// outils doivent parler le meme vocabulaire). `syslogd` n'est pas dans le
    /// script mais y reste : une protection en trop est sans danger.
    static let protectedNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "logind",
        "SystemUIServer",
        "mds", "mds_stores",
        "coreaudiod", "bluetoothd", "securityd", "opendirectoryd", "configd",
        "notifyd",
        "distnoted", "cfprefsd", "diskarbitrationd", "powerd", "hidd",
        "kextd", "nsurlsessiond",
        "Dock", "Finder", "Spotlight", "ControlCenter", "UserEventAgent",
        "runningboardd",
        "sudo", "bash", "zsh", "sh", "login", "Terminal", "iTerm2", "sshd",
        "syslogd",
    ]

    public static func score(cpu: Double, memMB: Int) -> Double {
        cpu + Double(memMB) / 1024.0 * 10.0
    }

    public static func isGuilty(score: Double, cpu: Double, memMB: Int) -> Bool {
        score >= thresholdScore || cpu >= thresholdCPU || memMB >= thresholdMemMB
    }

    public static func isProtected(name: String, pid: Int32) -> Bool {
        // Les PID 0 et 1 sont proteges par leur position, quel que soit le nom
        // rapporte : c'est le noyau et le premier processus.
        if pid <= 1 { return true }
        if protectedNames.contains(name) { return true }
        // Les processus Spotlight de reindexation/synchronisation portent un
        // suffixe variable (mdworker_shared, mdworker32, mdsync_...). Le
        // script les capture par motif shell (mdworker*, mdsync*), pas par
        // nom exact : un mdworker_shared apres reindexation consomme
        // couramment plusieurs Go et ne doit pas apparaitre arretable.
        if name.hasPrefix("mdworker") || name.hasPrefix("mdsync") { return true }
        return false
    }

    // Note de conception : le script protege aussi son propre PID ($$),
    // parce que le script EST le processus qui collecte et pourrait en
    // theorie s'auto-lister. Cote Swift, `analyze` est une fonction pure —
    // elle ne connait ni PID ni ProcessInfo, et n'en a pas besoin pour
    // rester pure. L'equivalent (ne jamais proposer d'arreter le processus
    // de l'application elle-meme) appartient au futur composant qui execute
    // reellement le kill, pas a ce moteur de jugement : c'est lui qui doit
    // comparer le PID candidat a `ProcessInfo.processInfo.processIdentifier`
    // avant d'agir. Documente ici pour que la tache qui ajoutera ce
    // composant n'oublie pas la regle.

    /// Produit les diagnostics et le verdict. Fonction pure : aucun appel
    /// systeme, donc entierement testable — et le verdict se derive de la
    /// severite maximale, jamais d'un libelle d'affichage.
    ///
    /// Tous les releves sont optionnels : une mesure que le systeme n'a pas
    /// rendue vaut `nil`, jamais zero. Chaque `nil` produit son propre
    /// diagnostic, parce qu'un seuil qui ne se declenche pas faute de donnee
    /// est indiscernable d'un seuil qui ne se declenche pas parce que tout va
    /// bien — et c'est le second que l'utilisateur lit.
    public static func analyze(cpu: CPUSample?,
                               load: LoadSample?,
                               memory: MemorySample?,
                               swap: SwapSample?,
                               throttle: ThrottleSample,
                               guiltyCount: Int?,
                               ncpu: Int) -> (diagnostics: [Diagnostic],
                                             verdict: VerdictLabel) {
        var diags: [Diagnostic] = []

        guard let speedLimit = throttle.speedLimit else {
            // Sans cette phrase, la disparition d'`IOPMCopyCPUPowerStatus`
            // effacait `throttle`, `throttle_cause_*` et `battery_service`
            // d'un coup, et le verdict passait au vert : le diagnostic pour
            // lequel ce projet existe s'evaporait en silence.
            diags.append(Diagnostic(
                code: "throttle_unavailable", severity: severityUnavailable,
                message: tr("Bridage CPU illisible (IOPMCopyCPUPowerStatus indisponible) : "
                          + "impossible de dire si le processeur tourne à pleine vitesse.",
                            "CPU throttling can’t be read (IOPMCopyCPUPowerStatus unavailable): "
                          + "can’t tell whether the processor is running at full speed.")))
            return rest(&diags, cpu: cpu, load: load, memory: memory, swap: swap,
                        guiltyCount: guiltyCount, ncpu: ncpu)
        }

        if speedLimit < 100 {
            let sev = speedLimit <= 40 ? 3 : (speedLimit <= 70 ? 2 : 1)
            let lost = 100 - speedLimit
            diags.append(Diagnostic(
                code: "throttle", severity: sev,
                message: tr("Le CPU est bridé à \(speedLimit)% de sa vitesse "
                          + "(\(lost)% de performance perdue).",
                            "The CPU is throttled to \(speedLimit)% of its speed "
                          + "(\(lost)% of performance lost).")))

            switch throttle.cause {
            case .chaleur?:
                diags.append(Diagnostic(
                    code: "throttle_cause_heat", severity: sev,
                    message: tr("Cause : la chaleur (macOS a enregistré une alerte thermique). "
                              + "Vérifiez que les grilles ne sont pas obstruées.",
                                "Cause: heat (macOS recorded a thermal warning). "
                              + "Check that the vents are not blocked.")))
            case .alimentation?:
                // Le cas trompeur : machine tiede, ventilateurs a fond, et un
                // bridage severe qui n'a rien de thermique.
                var msg = tr("Cause : l'alimentation, pas la chaleur - macOS n'a enregistré "
                           + "aucune alerte thermique.",
                             "Cause: power, not heat - macOS recorded no thermal warning.")
                if throttle.powerSource == .batterie {
                    if let p = throttle.battery.percent {
                        msg += tr(" La machine tourne sur batterie à \(p)%.",
                                  " The Mac is running on battery at \(p)%.")
                    }
                    msg += tr(" Branchez le chargeur.", " Plug in the charger.")
                } else {
                    if let p = throttle.battery.percent {
                        msg += tr(" Chargeur branché, batterie à \(p)%.",
                                  " Charger connected, battery at \(p)%.")
                    }
                    // Ne rien promettre ici : sur une batterie usee, recharger
                    // ne leve pas forcement le bridage.
                    msg += tr(" Le bridage peut persister le temps que la batterie remonte, "
                            + "ou tant qu'elle n'est pas remplacée.",
                              " Throttling may last while the battery recovers, "
                            + "or until it is replaced.")
                }
                diags.append(Diagnostic(code: "throttle_cause_power",
                                        severity: sev, message: msg))

                // Meme liste que `PowerMetrics.cause` : celle qui conclut
                // `.alimentation` et celle qui l'explique doivent reconnaitre
                // le meme vocabulaire, sinon une batterie "Check Battery"
                // faisait conclure a l'alimentation sans jamais dire pourquoi.
                if let c = throttle.battery.condition,
                   PowerMetrics.degradedBatteryConditions.contains(c) {
                    var m = tr("Batterie déclarée \"\(c)\" par macOS",
                               "Battery reported as \"\(c)\" by macOS")
                    if let n = throttle.battery.cycles {
                        m += tr(" après \(n) cycles", " after \(n) cycles")
                    }
                    m += tr(" : elle ne fournit plus le courant demande.",
                            ": it no longer delivers the power requested.")
                    diags.append(Diagnostic(code: "battery_service",
                                            severity: 3, message: m))
                }
            case .inconnue?:
                diags.append(Diagnostic(
                    code: "throttle_cause_unknown", severity: sev,
                    message: tr("Cause indéterminée : aucune alerte thermique "
                              + "alors que la machine est sur secteur.",
                                "Cause unknown: no thermal warning "
                              + "even though the Mac is plugged in.")))
            case .aucun?:
                break
            case nil:
                // `speedLimit` lu mais `cause` absente : la cause se derive du
                // bridage, donc ce couple ne se produit pas dans le moteur. Un
                // document decode d'ailleurs pourrait le porter — on le dit
                // plutot que de laisser un bridage sans explication.
                diags.append(Diagnostic(
                    code: "throttle_cause_unavailable", severity: sev,
                    message: tr("Cause du bridage illisible : macOS n'a pas rendu "
                              + "l'état d'alerte thermique.",
                                "Can’t read the cause of throttling: macOS did not return "
                              + "the thermal warning state.")))
            }
        }

        return rest(&diags, cpu: cpu, load: load, memory: memory, swap: swap,
                    guiltyCount: guiltyCount, ncpu: ncpu)
    }

    /// Suite commune de `analyze` : tout ce qui ne depend pas du bridage.
    /// Isolee pour que le chemin "bridage illisible" traverse exactement les
    /// memes regles que le chemin normal, sans duplication.
    private static func rest(_ diags: inout [Diagnostic],
                             cpu: CPUSample?,
                             load: LoadSample?,
                             memory: MemorySample?,
                             swap: SwapSample?,
                             guiltyCount: Int?,
                             ncpu: Int) -> (diagnostics: [Diagnostic],
                                            verdict: VerdictLabel) {
        if let swap {
            if swap.usedMB > 1024 {
                diags.append(Diagnostic(code: "swap_critical", severity: 3,
                    message: tr("\(swap.usedMB) Mo de swap actif : la RAM est saturée.",
                                "\(swap.usedMB) MB of swap in use: RAM is full.")))
            } else if swap.usedMB > 128 {
                diags.append(Diagnostic(code: "swap_pressure", severity: 2,
                    message: tr("\(swap.usedMB) Mo de swap utilisé : la mémoire commence à manquer.",
                                "\(swap.usedMB) MB of swap in use: memory is starting to run short.")))
            }
        } else {
            diags.append(Diagnostic(
                code: "swap_unavailable", severity: severityUnavailable,
                message: tr("Swap illisible (vm.swapusage indisponible) : "
                          + "aucune donnée de pagination pour cet instantané.",
                            "Swap can’t be read (vm.swapusage unavailable): "
                          + "no paging data for this snapshot.")))
        }

        if let memory {
            if memory.percent >= 90 {
                diags.append(Diagnostic(code: "mem_critical", severity: 3,
                    message: tr("Mémoire à \(memory.percent)% : plus de marge disponible.",
                                "Memory at \(memory.percent)%: no headroom left.")))
            } else if memory.percent >= 80 {
                // Ce palier montait la severite sans produire de diagnostic dans la
                // premiere version du script : l'interface affichait alors un
                // verdict non vert que rien n'expliquait.
                diags.append(Diagnostic(code: "mem_pressure", severity: 1,
                    message: tr("Mémoire à \(memory.percent)% : la marge se réduit.",
                                "Memory at \(memory.percent)%: headroom is shrinking.")))
            }
        } else {
            diags.append(Diagnostic(
                code: "mem_unavailable", severity: severityUnavailable,
                message: tr("Mémoire illisible (host_statistics64 indisponible) : "
                          + "aucune donnée d'occupation pour cet instantané.",
                            "Memory can’t be read (host_statistics64 unavailable): "
                          + "no usage data for this snapshot.")))
        }

        if let load {
            if load.percent >= 200 {
                diags.append(Diagnostic(code: "load_saturated", severity: 3,
                    message: tr("Charge moyenne \(String(format: "%.2f", load.m1)) pour \(ncpu) threads "
                              + "(\(load.trend.rawValue)) : la file d'attente est saturée.",
                                "Load average \(String(format: "%.2f", load.m1)) for \(ncpu) threads "
                              + "(\(load.trend.rawValue)): the queue is saturated.")))
            } else if load.percent >= 100 {
                diags.append(Diagnostic(code: "load_max", severity: 2,
                    message: tr("Charge moyenne \(String(format: "%.2f", load.m1)) pour \(ncpu) threads "
                              + "(\(load.trend.rawValue)) : la machine est au maximum.",
                                "Load average \(String(format: "%.2f", load.m1)) for \(ncpu) threads "
                              + "(\(load.trend.rawValue)): the Mac is at its limit.")))
            }
        } else {
            diags.append(Diagnostic(
                code: "load_unavailable", severity: severityUnavailable,
                message: tr("Charge système illisible (getloadavg a échoué) : "
                          + "aucune donnée de charge pour cet instantané.",
                            "System load can’t be read (getloadavg failed): "
                          + "no load data for this snapshot.")))
        }

        if let cpu {
            // Temps noyau qui ecrase le temps utilisateur : la machine s'occupe
            // d'elle-meme au lieu de travailler. Le coupable n'est alors pas dans
            // la liste, qui classe par CPU accumule — un processus qui meurt et
            // renait toutes les cinq secondes n'en accumule aucun.
            if cpu.system > 40 && cpu.system > cpu.user * 2 {
                diags.append(Diagnostic(code: "sys_dominant", severity: 2,
                    message: tr("Temps noyau \(String(format: "%.1f", cpu.system))% contre "
                              + "\(String(format: "%.1f", cpu.user))% utilisateur : la machine "
                              + "se débat au lieu de travailler. Cherchez une boucle de "
                              + "redémarrage plutôt qu'un gros processus :\n"
                              + "  ls -t ~/Library/Logs/DiagnosticReports | head",
                                "Kernel time \(String(format: "%.1f", cpu.system))% versus "
                              + "\(String(format: "%.1f", cpu.user))% user: the Mac "
                              + "is struggling instead of working. Look for a restart "
                              + "loop rather than a big process:\n"
                              + "  ls -t ~/Library/Logs/DiagnosticReports | head")))
            }
        } else {
            // Le CPU etait le seul releve de toute la chaine a coder un zero en
            // dur faute de mesure (revue finale, I4) : `busy: 0, idle: 100`,
            // c'est-a-dire la signature exacte d'une machine au repos, produite
            // a partir d'une cecite. `sys_dominant` ne se declenche evidemment
            // pas sans mesure : il compare deux composantes qui n'existent pas.
            diags.append(Diagnostic(
                code: "cpu_unavailable", severity: severityUnavailable,
                message: tr("Occupation CPU illisible (host_statistics indisponible) : "
                          + "aucune donnée d'occupation processeur pour cet instantané.",
                            "CPU usage can’t be read (host_statistics unavailable): "
                          + "no processor usage data for this snapshot.")))
        }

        if let guiltyCount {
            if guiltyCount > 0 {
                diags.append(Diagnostic(code: "guilty_procs", severity: 2,
                    message: tr("\(guiltyCount) processus dépasse(nt) les seuils de surcharge.",
                                guiltyCount == 1
                                ? "1 process exceeds the overload thresholds."
                                : "\(guiltyCount) processes exceed the overload thresholds.")))
            }
        } else {
            // La phrase disait "ps n'a pas repondu", ce qui est faux pendant
            // l'amorcage : `ps` a parfaitement repondu, il manquait seulement
            // une reference precedente pour calculer un taux. Elle couvre
            // maintenant les deux cas sans se tromper, et sans code de
            // diagnostic supplementaire — c'est la vue qui distingue les
            // quatre etats de la liste (`procsSampledAt` et `procsFailed`), pas
            // ce bandeau (re-revue de la vague finale).
            diags.append(Diagnostic(
                code: "procs_unavailable", severity: severityUnavailable,
                message: tr("Aucune mesure de processus exploitable pour cet "
                          + "instantané : aucun coupable ne peut être désigné.",
                            "No usable process measurement for this "
                          + "snapshot: no culprit can be identified.")))
        }

        if diags.isEmpty {
            diags.append(Diagnostic(code: "all_clear", severity: 0,
                message: tr("Rien à signaler : ressources et thermique dans le vert.",
                            "Nothing to report: resources and thermals are all in the green.")))
        }

        let severity = diags.map(\.severity).max() ?? 0
        return (diags, VerdictLabel(level: severity))
    }
}
