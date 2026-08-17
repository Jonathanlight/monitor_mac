import Darwin
import Foundation
import IOKit.ps

public struct PowerMetrics: Sendable {

    public init() {}

    // MARK: Bridage

    /// `IOPMCopyCPUPowerStatus` n'est pas declaree dans les en-tetes publics
    /// d'IOKit, mais le symbole est exporte par le framework. On le resout a
    /// l'execution plutot que de lier une declaration privee : si Apple le
    /// retire, on obtient nil et un mode degrade, pas un plantage au lancement.
    public func speedLimit() -> Int? {
        typealias Fn = @convention(c) (UnsafeMutablePointer<Unmanaged<CFDictionary>?>) -> Int32
        guard let handle = dlopen(
                "/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let sym = dlsym(handle, "IOPMCopyCPUPowerStatus")
        else { return nil }

        let fn = unsafeBitCast(sym, to: Fn.self)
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

    /// La chaleur est la cause la plus connue du bridage, pas la seule : une
    /// batterie usee qui ne fournit plus le courant crete fait brider tout
    /// autant, sur une machine tiede. Les deux pannes ne se soignent pas de la
    /// meme facon, donc on ne conclut pas a la chaleur sans l'avoir verifie.
    public static func cause(speedLimit: Int,
                             thermalPressure: Bool,
                             source: PowerSource,
                             condition: String?,
                             percent: Int?) -> ThrottleCause {
        guard speedLimit < 100 else { return .aucun }
        if thermalPressure { return .chaleur }
        if source == .batterie { return .alimentation }

        let degradee = ["Service Recommended", "Replace Soon", "Replace Now",
                        "Check Battery", "Service Battery"]
        if let c = condition, degradee.contains(c) { return .alimentation }
        if let p = percent, p < 20 { return .alimentation }
        return .inconnue
    }

    /// Pression thermique du systeme. `thermalState` ne dit pas la meme chose
    /// que l'ancienne alerte de `pmset -g therm`, mais elle est publique et
    /// suffit a repondre a la seule question qui compte ici : la machine
    /// signale-t-elle qu'elle a chaud ?
    public func thermalPressure() -> Bool {
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical: return true
        default: return false
        }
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
    /// on envoie `SIGTERM` (sortie propre si le processus cooperer) ; s'il
    /// tourne toujours 2 secondes plus tard, on envoie `SIGKILL`, qui ne peut
    /// etre ni ignore ni differe par un gestionnaire de signal, donc termine
    /// inconditionnellement le processus au plus tard a 12 secondes. Passe
    /// ce delai, la fonction renvoie `(nil, nil)` : une sante batterie
    /// inconnue est un etat prevu par le contrat.
    public func batteryHealth() -> (condition: String?, cycles: Int?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPPowerDataType"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (nil, nil) }

        let sigterm = DispatchWorkItem { [p] in p.terminate() }
        let sigkill = DispatchWorkItem { [p] in
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: sigterm)
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: sigkill)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        sigterm.cancel()
        sigkill.cancel()

        guard p.terminationReason == .exit, p.terminationStatus == 0 else { return (nil, nil) }
        guard let text = String(data: data, encoding: .utf8) else { return (nil, nil) }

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
