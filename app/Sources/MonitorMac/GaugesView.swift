import MonitorCore
import SwiftUI

/// Cinq jauges : CPU, charge, memoire, swap, bridage.
///
/// Chaque jauge affiche une mesure absente comme absente. Une barre a zero et
/// une mesure illisible se ressemblent trop pour partager le meme rendu — la
/// seconde ecrit un tiret cadratin.
struct GaugesView: View {
    let snapshot: Snapshot
    /// Les cinq historiques portent des trous (`nil`) et partagent le meme axe
    /// des temps : voir `Sampler.cpuHistory` et `Sparkline`.
    let cpu: [Double?]
    let mem: [Double?]
    let load: [Double?]
    let swap: [Double?]
    let throttle: [Double?]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 16) {
                gauge("CPU", value: snapshot.cpu.map(\.busy), unit: "%",
                      detail: snapshot.cpu.map {
                          String(format: "usr %.0f · sys %.0f", $0.user, $0.system)
                      } ?? "host_statistics muet",
                      history: cpu, maximum: 100)

                gauge("CHARGE", value: snapshot.load.map { Double($0.percent) }, unit: "%",
                      detail: snapshot.load.map {
                          String(format: "%.2f pour %d threads", $0.m1, snapshot.ncpu)
                      } ?? "getloadavg muet",
                      history: load, maximum: 200)

                gauge("MÉMOIRE", value: snapshot.memory.map { Double($0.percent) }, unit: "%",
                      detail: snapshot.memory.map { "\($0.usedMB) / \($0.totalMB) Mo" }
                              ?? "host_statistics64 muet",
                      history: mem, maximum: 100)

                gauge("SWAP", value: snapshot.swap.map { Double($0.percent) }, unit: "%",
                      detail: snapshot.swap.map { "\($0.usedMB) Mo actifs" }
                              ?? "vm.swapusage muet",
                      history: swap, maximum: 100)

                gauge("BRIDAGE", value: snapshot.throttle.speedLimit.map(Double.init), unit: "%",
                      detail: snapshot.throttle.cause?.rawValue ?? "IOPM muet",
                      history: throttle, maximum: 100)
            }

            // Le swap n'a pas de bouton dans la barre d'actions, et ce n'est
            // pas un oubli (spec 16.8) : macOS n'offre aucun moyen supporte
            // de le liberer. Un bouton qui ne liberait rien serait exactement
            // le mensonge que ce projet passe son temps a traquer.
            //
            // Placee sous la rangee entiere plutot que dans la colonne SWAP
            // elle-meme (tache 8) : les cinq jauges se partagent une largeur
            // egale via `maxWidth: .infinity`, et a la largeur minimale de la
            // fenetre (900 pt) une colonne ne fait qu'environ un cinquieme de
            // ca — la phrase s'y serait retrouvee coupee sur sept ou huit
            // lignes, disproportionnee par rapport aux quatre autres jauges.
            // Le prefixe "SWAP :" la rattache sans ambiguite a sa jauge.
            Text("SWAP : macOS n'offre aucun moyen supporté de libérer le swap. "
                 + "Seule la baisse de la pression mémoire y contribue, et le "
                 + "swap déjà alloué ne rétrécit généralement qu'au redémarrage.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func gauge(_ title: String, value: Double?, unit: String,
                       detail: String, history: [Double?], maximum: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let value {
                Text(String(format: "%.0f%@", value, unit))
                    .font(.system(.title2, design: .rounded).monospacedDigit())
            } else {
                // Mesure absente : un tiret, jamais un zero.
                Text("—").font(.system(.title2, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Sparkline(values: history, maximum: maximum)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
