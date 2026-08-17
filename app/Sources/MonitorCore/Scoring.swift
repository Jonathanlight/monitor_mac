import Foundation

public enum Scoring {

    // Seuils calibres pour designer ce qui vaut la peine d'etre arrete, pas
    // pour compter les processus actifs.
    public static let thresholdScore = 50.0
    public static let thresholdCPU = 50.0
    public static let thresholdMemMB = 2048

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
    public static func analyze(cpu: CPUSample,
                               load: LoadSample,
                               memory: MemorySample,
                               swap: SwapSample,
                               throttle: ThrottleSample,
                               guiltyCount: Int,
                               ncpu: Int) -> (diagnostics: [Diagnostic],
                                             verdict: VerdictLabel) {
        var diags: [Diagnostic] = []

        if throttle.speedLimit < 100 {
            let sev = throttle.speedLimit <= 40 ? 3 : (throttle.speedLimit <= 70 ? 2 : 1)
            let lost = 100 - throttle.speedLimit
            diags.append(Diagnostic(
                code: "throttle", severity: sev,
                message: "Le CPU est bride a \(throttle.speedLimit)% de sa vitesse "
                       + "(\(lost)% de performance perdue)."))

            switch throttle.cause {
            case .chaleur:
                diags.append(Diagnostic(
                    code: "throttle_cause_heat", severity: sev,
                    message: "Cause : la chaleur (macOS a enregistre une alerte thermique). "
                           + "Verifiez que les grilles ne sont pas obstruees."))
            case .alimentation:
                // Le cas trompeur : machine tiede, ventilateurs a fond, et un
                // bridage severe qui n'a rien de thermique.
                var msg = "Cause : l'alimentation, pas la chaleur - macOS n'a enregistre "
                        + "aucune alerte thermique."
                if throttle.powerSource == .batterie {
                    if let p = throttle.battery.percent {
                        msg += " La machine tourne sur batterie a \(p)%."
                    }
                    msg += " Branchez le chargeur."
                } else {
                    if let p = throttle.battery.percent {
                        msg += " Chargeur branche, batterie a \(p)%."
                    }
                    // Ne rien promettre ici : sur une batterie usee, recharger
                    // ne leve pas forcement le bridage.
                    msg += " Le bridage peut persister le temps que la batterie remonte, "
                         + "ou tant qu'elle n'est pas remplacee."
                }
                diags.append(Diagnostic(code: "throttle_cause_power",
                                        severity: sev, message: msg))

                let degradee = ["Service Recommended", "Replace Soon", "Replace Now"]
                if let c = throttle.battery.condition, degradee.contains(c) {
                    var m = "Batterie declaree \"\(c)\" par macOS"
                    if let n = throttle.battery.cycles { m += " apres \(n) cycles" }
                    m += " : elle ne fournit plus le courant demande."
                    diags.append(Diagnostic(code: "battery_service",
                                            severity: 3, message: m))
                }
            case .inconnue:
                diags.append(Diagnostic(
                    code: "throttle_cause_unknown", severity: sev,
                    message: "Cause indeterminee : aucune alerte thermique "
                           + "alors que la machine est sur secteur."))
            case .aucun:
                break
            }
        }

        if swap.usedMB > 1024 {
            diags.append(Diagnostic(code: "swap_critical", severity: 3,
                message: "\(swap.usedMB) Mo de swap actif : la RAM est saturee."))
        } else if swap.usedMB > 128 {
            diags.append(Diagnostic(code: "swap_pressure", severity: 2,
                message: "\(swap.usedMB) Mo de swap utilise : la memoire commence a manquer."))
        }

        if memory.percent >= 90 {
            diags.append(Diagnostic(code: "mem_critical", severity: 3,
                message: "Memoire a \(memory.percent)% : plus de marge disponible."))
        } else if memory.percent >= 80 {
            // Ce palier montait la severite sans produire de diagnostic dans la
            // premiere version du script : l'interface affichait alors un
            // verdict non vert que rien n'expliquait.
            diags.append(Diagnostic(code: "mem_pressure", severity: 1,
                message: "Memoire a \(memory.percent)% : la marge se reduit."))
        }

        if load.percent >= 200 {
            diags.append(Diagnostic(code: "load_saturated", severity: 3,
                message: "Charge moyenne \(String(format: "%.2f", load.m1)) pour \(ncpu) threads "
                       + "(\(load.trend.rawValue)) : la file d'attente est saturee."))
        } else if load.percent >= 100 {
            diags.append(Diagnostic(code: "load_max", severity: 2,
                message: "Charge moyenne \(String(format: "%.2f", load.m1)) pour \(ncpu) threads "
                       + "(\(load.trend.rawValue)) : la machine est au maximum."))
        }

        // Temps noyau qui ecrase le temps utilisateur : la machine s'occupe
        // d'elle-meme au lieu de travailler. Le coupable n'est alors pas dans
        // la liste, qui classe par CPU accumule — un processus qui meurt et
        // renait toutes les cinq secondes n'en accumule aucun.
        if cpu.system > 40 && cpu.system > cpu.user * 2 {
            diags.append(Diagnostic(code: "sys_dominant", severity: 2,
                message: "Temps noyau \(String(format: "%.1f", cpu.system))% contre "
                       + "\(String(format: "%.1f", cpu.user))% utilisateur : la machine "
                       + "se debat au lieu de travailler. Cherchez une boucle de "
                       + "redemarrage plutot qu'un gros processus :\n"
                       + "  ls -t ~/Library/Logs/DiagnosticReports | head"))
        }

        if guiltyCount > 0 {
            diags.append(Diagnostic(code: "guilty_procs", severity: 2,
                message: "\(guiltyCount) processus depasse(nt) les seuils de surcharge."))
        }

        if diags.isEmpty {
            diags.append(Diagnostic(code: "all_clear", severity: 0,
                message: "Rien a signaler : ressources et thermique dans le vert."))
        }

        let severity = diags.map(\.severity).max() ?? 0
        return (diags, VerdictLabel(level: severity))
    }
}
