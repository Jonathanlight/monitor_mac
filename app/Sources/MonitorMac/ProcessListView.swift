import MonitorCore
import SwiftUI

/// `Table` exige des lignes identifiables. Le PID est unique a l'interieur d'un
/// instantane, ce qui suffit ici — la conformance vit dans la couche vue plutot
/// que dans le contrat, parce que c'est une exigence de SwiftUI, pas du modele.
extension ProcessSample: Identifiable {
    public var id: Int32 { pid }
}

/// Le classement des processus, trie a l'affichage.
///
/// Le `Snapshot` porte les ~780 processus de la machine ; la vue trie et
/// n'affiche que les dix premiers selon la cle choisie (spec 16.2). Trier ici
/// plutot que dans le moteur est ce qui rend le tri par memoire honnete : un
/// top-10 par score reordonne par memoire ne serait pas le top-10 par memoire.
///
/// L'age de l'echantillon est affiche en permanence, pas au-dela d'un seuil :
/// un seuil creerait deux regimes d'affichage dont l'un ment par omission.
struct ProcessListView: View {
    let snapshot: Snapshot

    enum Cle: String, CaseIterable, Identifiable {
        case score = "Score", cpu = "CPU", memoire = "Mémoire"
        var id: String { rawValue }
    }

    @State private var cle: Cle = .score

    private var classement: [ProcessSample] {
        let tries: [ProcessSample]
        switch cle {
        case .score:   tries = snapshot.processes.sorted { $0.score > $1.score }
        case .cpu:     tries = snapshot.processes.sorted { $0.cpu > $1.cpu }
        case .memoire: tries = snapshot.processes.sorted { $0.memMB > $1.memMB }
        }
        return Array(tries.prefix(Scoring.rankingSize))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Trier par", selection: $cle) {
                    ForEach(Cle.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Spacer()

                Text(ageDeLaMesure)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if !snapshot.procsAvailable {
                Text("Liste des processus illisible (ps n'a pas répondu).")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Table(classement) {
                TableColumn("PID") { p in
                    Text("\(p.pid)").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(60)

                TableColumn("Processus") { p in
                    HStack(spacing: 6) {
                        if p.isProtected {
                            // Protege et coupable se cumulent : un processus
                            // protege peut parfaitement etre celui qui pese.
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .help("Processus protégé : son arrêt casserait la session")
                        }
                        if p.guilty {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .help("Dépasse les seuils de surcharge")
                        }
                        Text(p.name)
                    }
                }

                TableColumn("CPU") { p in
                    Text(String(format: "%.1f %%", p.cpu)).monospacedDigit()
                }
                .width(70)

                TableColumn("Mémoire") { p in
                    Text("\(p.memMB) Mo").monospacedDigit()
                }
                .width(90)

                TableColumn("Score") { p in
                    Text(String(format: "%.1f", p.score)).monospacedDigit()
                }
                .width(70)
            }
            .frame(minHeight: 240)
        }
        .padding(.horizontal)
    }

    private var ageDeLaMesure: String {
        let age = Int(Date().timeIntervalSince(snapshot.procsSampledAt).rounded())
        let total = snapshot.processes.count
        return "\(total) processus · mesurés il y a \(max(0, age)) s"
    }
}
