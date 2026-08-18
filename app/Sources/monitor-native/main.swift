import Foundation
import MonitorCore

// Banc d'essai du moteur natif : emet un instantane en JSON, ou mesure le cout
// de la collecte. Sa raison d'etre est la comparaison avec monitor_mac.sh
// --json, deja eprouve par 120 tests.

let args = CommandLine.arguments.dropFirst()
let source = NativeSource()

if args.contains("--bench") {
    // Le premier instantane amorce les compteurs : il ne compte pas. Le cout
    // mesure couvre les deux verbes ensemble (rafraichir puis instantane),
    // comme le faisait l'ancien appel unique.
    try source.refreshProcesses()
    _ = try source.snapshot()
    var durations: [Double] = []
    for _ in 0..<3 {
        Thread.sleep(forTimeInterval: 0.5)
        let t0 = Date()
        try source.refreshProcesses()
        _ = try source.snapshot()
        durations.append(Date().timeIntervalSince(t0) * 1000)
    }
    let moyenne = durations.reduce(0, +) / Double(durations.count)
    print(String(format: "instantane : %.0f ms en moyenne (%@)",
                 moyenne,
                 durations.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
    exit(0)
}

// Deux instantanes espaces : le premier n'a aucun taux a rapporter.
try source.refreshProcesses()
_ = try source.snapshot()
Thread.sleep(forTimeInterval: 1.0)
try source.refreshProcesses()
let snap = try source.snapshot()

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
encoder.dateEncodingStrategy = .iso8601
let data = try encoder.encode(snap)
FileHandle.standardOutput.write(data)
FileHandle.standardOutput.write(Data("\n".utf8))
