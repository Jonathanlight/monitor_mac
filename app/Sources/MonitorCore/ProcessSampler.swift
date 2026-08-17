import Foundation

public struct RawProcess: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpuSeconds: Double
    public let rssMB: Int
}

public struct ProcessRate: Sendable, Equatable {
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let memMB: Int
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

    public func raw() throws -> [RawProcess] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        // `time` est le temps CPU cumule : c'est lui qui permet un taux par
        // difference. La colonne `%cpu` de ps rapporte une moyenne depuis le
        // lancement du processus, ce qui masque un pic recent comme une
        // accalmie — elle est inutilisable pour un moniteur.
        p.arguments = ["-Ao", "pid,time,rss,comm"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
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
            // Trois premiers champs numeriques, puis le reste est le chemin —
            // qui peut contenir des espaces, d'ou le decoupage borne.
            let parts = line.split(separator: " ", maxSplits: 3,
                                   omittingEmptySubsequences: true)
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let rssKB = Int(parts[2]),
                  let seconds = parseTime(String(parts[1]))
            else { continue }

            let path = parts[3].trimmingCharacters(in: .whitespaces)
            let name = path.split(separator: "/").last.map(String.init) ?? path
            guard !name.isEmpty else { continue }

            result.append(RawProcess(pid: pid, name: name,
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
    /// renvoie zero partout : sans point de comparaison, tout chiffre serait
    /// invente.
    public func sample() throws -> [ProcessRate] {
        let now = Date()
        let procs = try raw()

        var rates: [ProcessRate] = []
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0

        for p in procs {
            let percent = Self.computePercent(previous: previous[p.pid],
                                              current: p, elapsed: elapsed)
            rates.append(ProcessRate(pid: p.pid, name: p.name,
                                     cpuPercent: percent, memMB: p.rssMB))
        }

        previous = Dictionary(procs.map { ($0.pid, $0) },
                              uniquingKeysWith: { a, _ in a })
        previousDate = now
        return rates
    }
}
