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

                if let age = ageDeLaMesure {
                    Text(age)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            // Le bandeau suit `procsFailed`, jamais l'absence de date : un `ps`
            // mort depuis le lancement doit se dire, et c'est justement le cas
            // ou il n'y a aucune date (re-revue de la vague finale).
            if snapshot.procsFailed {
                Text(snapshot.procsSampledAt == nil
                     // Rien n'a jamais pu etre mesure : ne promettons pas une
                     // premiere mesure qui ne viendra peut-etre jamais.
                     ? "Liste des processus illisible (ps n'a pas répondu) — "
                       + "aucune mesure valable depuis le lancement."
                     // Une mesure valable existe : la liste reste affichee,
                     // figee, et l'en-tete dit depuis quand.
                     : "Liste des processus illisible (ps n'a pas répondu) — "
                       + "affichage figé sur la dernière mesure.")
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

    /// Quatre etats (revue finale C1 et I3, complete par sa re-revue) :
    ///
    /// - jamais mesuree, sans echec : la liste n'existe pas encore. Il faut deux
    ///   passages de `ps` pour connaitre un taux, soit 3 a 9 secondes au
    ///   lancement. Annoncer "0 processus mesures il y a 0 s" pendant ce temps
    ///   serait un zero presente comme frais ;
    /// - jamais mesuree, avec echec : `ps` est mort depuis le lancement (bac a
    ///   sable, borne de duree, machine en detresse). Aucun age a donner, et
    ///   surtout pas "premiere mesure en cours" pour une mesure qui ne viendra
    ///   jamais : le bandeau orange dit tout, l'en-tete se tait ;
    /// - mesuree : l'age reel, en permanence et sans seuil ;
    /// - illisible avec une date : l'age de la derniere mesure valable, celle
    ///   qui est affichee — elle vieillit a l'ecran, ce qui est exactement
    ///   l'information utile.
    private var ageDeLaMesure: String? {
        guard let date = snapshot.procsSampledAt else {
            return snapshot.procsFailed
                ? nil
                : "Première mesure de la liste en cours…"
        }
        let age = max(0, Int(Date().timeIntervalSince(date).rounded()))
        let total = snapshot.processes.count
        if !snapshot.procsAvailable {
            return "\(total) processus · dernière mesure valable il y a \(age) s"
        }
        return "\(total) processus · mesurés il y a \(age) s"
    }
}
