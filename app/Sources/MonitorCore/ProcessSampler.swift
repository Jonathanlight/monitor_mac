import Foundation

public struct RawProcess: Sendable, Equatable {
    public let pid: Int32
    public let uid: uid_t
    public let name: String
    public let cpuSeconds: Double
    public let rssMB: Int
}

public struct ProcessRate: Sendable, Equatable {
    public let pid: Int32
    public let uid: uid_t
    public let name: String
    public let cpuPercent: Double
    public let memMB: Int
}

/// Un releve de `ps`, et la seule chose qui distingue un releve mesure d'un
/// releve qui ne mesure rien.
///
/// Le tout premier releve n'a pas de reference precedente : `computePercent`
/// rend zero pour chaque processus, par construction. Ce n'est pas une machine
/// au repos, c'est une absence de mesure — et l'annoncer comme une mesure est
/// exactement la faute que ce projet interdit. L'information voyage avec le
/// releve plutot que dans une propriete a consulter avant l'appel : ainsi
/// l'appelant ne peut pas la lire trop tard, quand `sample()` a deja pose sa
/// reference (revue finale, C1).
public struct ProcessReleve: Sendable, Equatable {
    public let rates: [ProcessRate]
    /// Vrai quand ce releve n'avait aucune reference : tous ses taux valent
    /// zero et aucun d'eux ne mesure quoi que ce soit.
    public let amorcage: Bool
}

/// Lit la liste des processus via `ps`.
///
/// Les API natives seraient plus rapides, mais macOS refuse `proc_pid_rusage`
/// et `proc_pidinfo` sur les processus d'un autre utilisateur : 445 lisibles
/// sur 750, et les absents sont WindowServer, kernel_task et launchd, soit les
/// premiers consommateurs. Une liste amputee de son sommet ne vaut rien pour un
/// moniteur.
public final class ProcessSampler: @unchecked Sendable {

    // Le releve precedent complet (pas seulement le temps cumule) : un delta
    // de temps CPU ne veut rien dire si le PID a ete recycle entre-temps.
    private var previous: [Int32: RawProcess] = [:]
    private var previousDate: Date?

    public init() {}

    /// `ps` n'a pas repondu dans les temps, ou pas repondu du tout. C'est une
    /// absence de mesure, jamais une liste vide : une liste vide se lirait
    /// comme une machine sans processus, donc parfaitement calme.
    public struct PsIllisible: Error {}

    /// Borne de duree de `ps` (revue finale, I5).
    ///
    /// `ps` etait le seul des trois sous-processus du moteur a ne pas passer
    /// par `GuardedProcess`, alors que deux commentaires affirmaient le
    /// contraire. C'est aussi le plus expose : il tourne toutes les 2 a 15
    /// secondes pendant des heures, la ou `system_profiler` ne tourne qu'une
    /// fois. Un `ps` coince sur un verrou de la table des processus — ce qui
    /// arrive precisement sur la machine en detresse que cet outil existe pour
    /// observer — bloquait definitivement un fil du pool cooperatif.
    ///
    /// 5 s puis 6 s : vingt fois le cout mesure sur machine bridee (250 ms a
    /// 1,5 s), assez large pour ne jamais couper une mesure lente, assez court
    /// pour qu'un blocage se voie au tour suivant.
    static let softTimeout: TimeInterval = 5
    static let hardTimeout: TimeInterval = 6

    public func raw() throws -> [RawProcess] {
        // `time` est le temps CPU cumule : c'est lui qui permet un taux par
        // difference. La colonne `%cpu` de ps rapporte une moyenne depuis le
        // lancement du processus, ce qui masque un pic recent comme une
        // accalmie — elle est inutilisable pour un moniteur.
        // `uid` s'insere entre `pid` et `time` : c'est l'uid numerique, jamais
        // le nom d'utilisateur, que `ps` tronque et que deux comptes peuvent
        // partager en prefixe.
        guard let data = GuardedProcess.run(executable: "/bin/ps",
                                            arguments: ["-Ao", "pid,uid,time,rss,comm"],
                                            softTimeout: Self.softTimeout,
                                            hardTimeout: Self.hardTimeout)
        else { throw PsIllisible() }
        return Self.parse(String(decoding: data, as: UTF8.self))
    }

    public static func parse(_ output: String) -> [RawProcess] {
        var result: [RawProcess] = []
        let allLines = output.split(separator: "\n")
        // `raw()` fournit toujours l'entete de `ps`, mais `parse(_:)` est une
        // API publique : ne retirer la premiere ligne que si c'est bien un
        // entete (elle ne commence pas par un chiffre une fois les espaces de
        // tete supprimes), sinon la seule ligne de donnees serait perdue.
        let firstLooksLikeHeader = allLines.first.map { line -> Bool in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.first?.isNumber != true
        } ?? false
        let lines = firstLooksLikeHeader ? allLines.dropFirst() : allLines[...]
        for line in lines {
            // Quatre premiers champs numeriques (pid, uid, time, rss), puis le
            // reste est le chemin — qui peut contenir des espaces, d'ou le
            // decoupage borne.
            let parts = line.split(separator: " ", maxSplits: 4,
                                   omittingEmptySubsequences: true)
            guard parts.count == 5,
                  let pid = Int32(parts[0]),
                  let uid = uid_t(parts[1]),
                  let rssKB = Int(parts[3]),
                  let seconds = parseTime(String(parts[2]))
            else { continue }

            let path = parts[4].trimmingCharacters(in: .whitespaces)
            let name = path.split(separator: "/").last.map(String.init) ?? path
            guard !name.isEmpty else { continue }

            result.append(RawProcess(pid: pid, uid: uid, name: name,
                                     cpuSeconds: seconds,
                                     rssMB: rssKB / 1024))
        }
        return result
    }

    /// `ps` ecrit les durees en `MM:SS.ss` ou `HH:MM:SS` selon leur longueur.
    /// `ps` n'emet jamais de duree sans `:` ; l'exiger evite qu'un champ
    /// numerique errone (colonne decalee sur une ligne malformee) ne soit
    /// pris pour un temps en secondes.
    static func parseTime(_ s: String) -> Double? {
        guard s.contains(":") else { return nil }
        let parts = s.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total: Double = 0
        for part in parts {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Taux CPU entre deux releves d'un meme PID. Isole en fonction pure pour
    /// etre teste sans dependre d'un vrai sous-processus `ps`.
    ///
    /// Un PID recycle entre deux echantillons produirait un delta invente si
    /// on comparait aveuglement les temps cumules : deux garde-fous, aucun ne
    /// suffisant seul.
    /// - Le nom doit correspondre : un nom different au meme PID signifie un
    ///   autre processus, taux a zero comme pour un nouveau venu.
    /// - Le temps CPU cumule ne decroit jamais pour un meme processus : s'il a
    ///   baisse, c'est forcement un autre processus, meme homonyme (courant
    ///   avec des processus auxiliaires relances en boucle).
    static func computePercent(previous: RawProcess?, current: RawProcess,
                                elapsed: TimeInterval) -> Double {
        guard elapsed > 0, let before = previous else { return 0 }
        guard before.name == current.name else { return 0 }
        guard current.cpuSeconds >= before.cpuSeconds else { return 0 }
        let delta = current.cpuSeconds - before.cpuSeconds
        guard delta > 0 else { return 0 }
        return delta / elapsed * 100
    }

    /// Taux d'occupation depuis l'echantillon precedent. Le premier appel
    /// renvoie zero partout — sans point de comparaison, tout chiffre serait
    /// invente — et le signale par `ProcessReleve.amorcage`, pour qu'aucun
    /// appelant ne prenne ces zeros pour une mesure.
    public func sample() throws -> ProcessReleve {
        let now = Date()
        let amorcage = previousDate == nil
        let procs = try raw()

        var rates: [ProcessRate] = []
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0

        for p in procs {
            let percent = Self.computePercent(previous: previous[p.pid],
                                              current: p, elapsed: elapsed)
            rates.append(ProcessRate(pid: p.pid, uid: p.uid, name: p.name,
                                     cpuPercent: percent, memMB: p.rssMB))
        }

        previous = Dictionary(procs.map { ($0.pid, $0) },
                              uniquingKeysWith: { a, _ in a })
        previousDate = now
        return ProcessReleve(rates: rates, amorcage: amorcage)
    }
}
