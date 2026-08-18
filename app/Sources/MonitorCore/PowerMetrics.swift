import Darwin
import Foundation
import IOKit.ps

public struct PowerMetrics: Sendable {

    public init() {}

    // MARK: Bridage

    private typealias CopyCPUPowerStatus =
        @convention(c) (UnsafeMutablePointer<Unmanaged<CFDictionary>?>) -> Int32

    /// `IOPMCopyCPUPowerStatus` n'est pas declaree dans les en-tetes publics
    /// d'IOKit, mais le symbole est exporte par le framework. On le resout a
    /// l'execution plutot que de lier une declaration privee : si Apple le
    /// retire, on obtient nil et un mode degrade, pas un plantage au lancement.
    ///
    /// Resolu une seule fois (revue finale, mineur) : `speedLimit()` est appele
    /// une fois par seconde pendant des heures, et refaire `dlopen` a chaque
    /// appel incrementait le compteur de references du handle sans jamais
    /// appeler `dlclose`. Un `static let` fait le travail une fois pour toutes,
    /// paresseusement et de facon atomique. Le handle n'est volontairement
    /// jamais ferme : le framework reste charge pour la vie du processus, ce
    /// qui est exactement ce qu'on veut d'un symbole relu chaque seconde.
    private static let copyCPUPowerStatus: CopyCPUPowerStatus? = {
        guard let handle = dlopen(
                "/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let sym = dlsym(handle, "IOPMCopyCPUPowerStatus")
        else { return nil }
        return unsafeBitCast(sym, to: CopyCPUPowerStatus.self)
    }()

    public func speedLimit() -> Int? {
        guard let fn = Self.copyCPUPowerStatus else { return nil }
        var out: Unmanaged<CFDictionary>?
        guard fn(&out) == 0,
              let dict = out?.takeRetainedValue() as? [String: Any],
              let limit = dict["CPU_Speed_Limit"] as? Int
        else { return nil }
        return limit
    }

    public static func level(speedLimit: Int) -> ThrottleLevel {
        switch speedLimit {
        case ...40: return .critique
        case ...70: return .eleve
        case ..<100: return .modere
        default: return .normal
        }
    }

    /// Vocabulaire des conditions de batterie degradees, en un seul endroit.
    ///
    /// Deux listes existaient : cinq libelles ici pour conclure a
    /// `.alimentation`, trois dans `Scoring.analyze` pour emettre
    /// `battery_service`. Une batterie declaree "Check Battery" faisait donc
    /// conclure `.alimentation` sans que rien n'explique pourquoi — un verdict
    /// sans sa raison. Les deux lecteurs partagent desormais cette liste.
    ///
    /// Elle couvre le vocabulaire des deux modes de `system_profiler` : le
    /// mode texte ("Service Recommended", "Replace Soon", "Replace Now") et le
    /// mode `-json` ("Check Battery", "Service Battery"), qui divergeaient au
    /// meme instant sur cette machine (tache 3, etape 5).
    public static let degradedBatteryConditions: Set<String> = [
        "Service Recommended", "Replace Soon", "Replace Now",
        "Check Battery", "Service Battery",
    ]

    /// La chaleur est la cause la plus connue du bridage, pas la seule : une
    /// batterie usee qui ne fournit plus le courant crete fait brider tout
    /// autant, sur une machine tiede. Les deux pannes ne se soignent pas de la
    /// meme facon, donc on ne conclut pas a la chaleur sans l'avoir verifie.
    ///
    /// - Parameter thermalWarning: macOS a-t-il **enregistre** une alerte
    ///   thermique (cf. `thermalWarningRecorded()`) ? `nil` si le signal n'a
    ///   pas pu etre lu — on ne peut alors ni conclure a la chaleur ni
    ///   l'ecarter, et repondre `.alimentation` reviendrait a affirmer une
    ///   absence d'alerte qu'on n'a pas constatee.
    public static func cause(speedLimit: Int,
                             thermalWarning: Bool?,
                             source: PowerSource,
                             condition: String?,
                             percent: Int?) -> ThrottleCause {
        guard speedLimit < 100 else { return .aucun }
        guard let thermalWarning else { return .inconnue }
        if thermalWarning { return .chaleur }
        if source == .batterie { return .alimentation }

        if let c = condition, degradedBatteryConditions.contains(c) { return .alimentation }
        if let p = percent, p < 20 { return .alimentation }
        return .inconnue
    }

    /// macOS a-t-il enregistre une alerte thermique ?
    ///
    /// C'est la question que pose `monitor_mac.sh` (`pmset -g therm`), et ce
    /// n'est pas celle a laquelle repond `ProcessInfo.thermalState`, lu ici
    /// jusqu'a la revue finale. `thermalState` est une **pression thermique
    /// instantanee**, que macOS derive en partie du `CPU_Speed_Limit`
    /// lui-meme : le signal est circulaire, tout bridage finit par etre
    /// annonce comme "chaleur". Mesure sur cette machine, en continu, le
    /// moteur natif concluait `chaleur` la ou le script conclut
    /// `alimentation` — et envoyait verifier des grilles d'aeration alors que
    /// la batterie est declaree `Service Recommended` apres 1579 cycles.
    ///
    /// Aucune API IOKit publique ne porte le meme signal : `IOPMrootDomain`
    /// n'expose ni le niveau d'alerte enregistre ni son historique, et la
    /// notification `kIOPMThermalWarningNotificationKey` ne renseigne que
    /// l'etat courant, pas le fait qu'une alerte ait ete enregistree. Le
    /// signal du script n'a donc qu'une seule source accessible sans
    /// privileges : `pmset -g therm`. Le sous-processus est un cout accepte —
    /// mesure a 50-60 ms sur cette machine bridee a 20 % — et il n'est paye
    /// que lorsque le CPU est effectivement bride (cf. `NativeSource`).
    ///
    /// Ce n'est pas une entorse a la regle "ne jamais parser de l'affichage" :
    /// `pmset -g therm` est la seule publication de ce signal, comme `ps` est
    /// la seule liste de processus lisible sans privileges (spec §3.1). La
    /// regle interdit de *deriver une donnee d'une chaine destinee a
    /// l'affichage alors qu'une mesure existe ailleurs* ; ici, il n'y a pas
    /// d'ailleurs.
    ///
    /// - Returns: `true` si une alerte est enregistree, `false` si macOS dit
    ///   explicitement le contraire, `nil` si `pmset` n'a pas pu etre lu.
    public func thermalWarningRecorded() -> Bool? {
        guard let data = GuardedProcess.run(executable: "/usr/bin/pmset",
                                            arguments: ["-g", "therm"],
                                            softTimeout: 3, hardTimeout: 4),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return Self.parseThermalWarning(text)
    }

    /// Reproduit terme a terme le `case` de `collect_throttle`
    /// (monitor_mac.sh:475-481) : la phrase de negation l'emporte, puis le
    /// motif `*[Tt]hermal*warning*`. Une sortie vide vaut `nil` — le script
    /// abandonne aussi la lecture dans ce cas (`[ -z "$out" ] && return 0`).
    static func parseThermalWarning(_ output: String) -> Bool? {
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if output.contains("No thermal warning level has been recorded") {
            return false
        }
        // Le motif shell accepte n'importe quelle occurrence de
        // "thermal"/"Thermal" suivie plus loin de "warning" ; on cherche donc
        // le dernier "warning" et on regarde ce qui le precede.
        guard let w = output.range(of: "warning", options: .backwards) else { return false }
        let head = output[..<w.lowerBound]
        return head.contains("thermal") || head.contains("Thermal")
    }

    // MARK: Batterie

    private func descriptor() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let d = IOPSGetPowerSourceDescription(blob, first)?.takeUnretainedValue()
                        as? [String: Any]
        else { return nil }
        return d
    }

    public func powerSource() -> PowerSource {
        guard let d = descriptor(),
              let state = d[kIOPSPowerSourceStateKey] as? String
        else { return .inconnue }
        switch state {
        case kIOPSACPowerValue: return .secteur
        case kIOPSBatteryPowerValue: return .batterie
        default: return .inconnue
        }
    }

    public func batteryPercent() -> Int? {
        guard let d = descriptor(),
              let cur = d[kIOPSCurrentCapacityKey] as? Int,
              let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return nil }
        return cur * 100 / max
    }

    /// Cycles et condition ne changent pas d'une seconde a l'autre, et
    /// `system_profiler` coute 3 secondes : cette lecture n'a sa place qu'au
    /// demarrage, jamais dans la boucle de rafraichissement.
    ///
    /// Verifie a l'execution sur cette machine (tache 3, etape 5) : le mode
    /// `-json` expose `sppower_battery_health_info.sppower_battery_health`,
    /// mais sur cette version de macOS ce champ vaut "Check Battery" alors
    /// que le mode texte (et le script de reference, qui parse la sortie
    /// texte a l'awk) donnent "Condition: Service Recommended" au meme
    /// instant, sur la meme batterie. Les deux modes de `system_profiler` ne
    /// derivent pas la meme categorisation a partir du meme etat materiel.
    /// La liste `degradee` de `cause(...)` couvre desormais le vocabulaire
    /// des deux modes ("Service Recommended", "Replace Soon", "Replace Now",
    /// "Check Battery", "Service Battery" — ronde de correction 1) : le mode
    /// lu ici reste le texte, mais rien ne garantit qu'une autre machine ou
    /// version de macOS ne produirait pas l'un ou l'autre vocabulaire par ce
    /// meme mode texte. On lit le mode texte, pas le JSON, malgre le code du
    /// brief.
    ///
    /// Borne dure a 12 secondes (ronde de correction 2) : `SIGTERM` seul
    /// (`Process.terminate()`) ne suffit pas a garantir une sortie — un
    /// processus qui l'ignore (`signal(SIGTERM, SIG_IGN)`) reste bloque
    /// indefiniment, verifie experimentalement par le relecteur (30s
    /// observees sur un binaire de test, potentiellement sans limite). A 10s,
    /// on envoie `SIGTERM` (sortie propre si le processus coopere) ; s'il
    /// tourne toujours 2 secondes plus tard, on envoie `SIGKILL`, qui ne peut
    /// etre ni ignore ni differe par un gestionnaire de signal, donc termine
    /// inconditionnellement le processus au plus tard a 12 secondes. Passe
    /// ce delai, la fonction renvoie `(nil, nil)` : une sante batterie
    /// inconnue est un etat prevu par le contrat. L'escalade elle-meme vit
    /// desormais dans `GuardedProcess`, partagee avec `ps` et `pmset`.
    public func batteryHealth() -> (condition: String?, cycles: Int?) {
        guard let data = GuardedProcess.run(
                executable: "/usr/sbin/system_profiler",
                arguments: ["SPPowerDataType"],
                softTimeout: 10, hardTimeout: 12),
              let text = String(data: data, encoding: .utf8)
        else { return (nil, nil) }

        // Premiere occurrence, comme l'awk du script de reference
        // (`{ ...; print $2; exit }`) : sur une configuration multi-batterie,
        // les deux lecteurs doivent s'arreter a la meme ligne plutot que
        // l'un a la premiere et l'autre a la derniere.
        var condition: String?
        var cycles: Int?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if condition == nil, line.hasPrefix("Condition:") {
                condition = line
                    .dropFirst("Condition:".count)
                    .trimmingCharacters(in: .whitespaces)
            } else if cycles == nil, line.hasPrefix("Cycle Count:") {
                let value = line
                    .dropFirst("Cycle Count:".count)
                    .trimmingCharacters(in: .whitespaces)
                cycles = Int(value)
            }
            if condition != nil, cycles != nil { break }
        }
        return (condition, cycles)
    }
}
