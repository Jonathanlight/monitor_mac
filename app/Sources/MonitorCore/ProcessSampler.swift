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

    private var previous: [Int32: Double] = [:]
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
        for line in output.split(separator: "\n").dropFirst() {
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
    static func parseTime(_ s: String) -> Double? {
        let parts = s.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total: Double = 0
        for part in parts {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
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
            var percent = 0.0
            if elapsed > 0, let before = previous[p.pid] {
                let delta = p.cpuSeconds - before
                if delta > 0 { percent = delta / elapsed * 100 }
            }
            rates.append(ProcessRate(pid: p.pid, name: p.name,
                                     cpuPercent: percent, memMB: p.rssMB))
        }

        previous = Dictionary(procs.map { ($0.pid, $0.cpuSeconds) },
                              uniquingKeysWith: { a, _ in a })
        previousDate = now
        return rates
    }
}
