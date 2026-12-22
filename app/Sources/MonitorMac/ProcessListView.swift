import MonitorApp
import MonitorCore
import SwiftUI

/// `ForEach` exige des lignes identifiables. Le PID est unique a l'interieur d'un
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

    /// Cible d'une confirmation d'arret en cours ; `nil` tant qu'aucun clic
    /// n'a ouvert le dialogue.
    @State private var cibleArret: ProcessSample?
    /// PID en cours d'arret : verrouille sa ligne seule, pas toute la table
    /// (l'attente entre SIGTERM et SIGKILL dure jusqu'a 3 s). Un ensemble,
    /// pas un simple optionnel : deux arrets peuvent se recouvrir dans le
    /// temps (clic sur A, puis sur B pendant les 3 s d'attente de A), et un
    /// slot unique ferait deverrouiller la ligne de l'un quand l'autre
    /// termine (ronde de correction 1).
    @State private var pidsEnCours: Set<Int32> = []
    @State private var messageArret: String?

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
                ChoixCle(cle: $cle)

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

            // Une grille plutot qu'un `Table` : dix lignes ne demandent ni
            // defilement ni colonnes redimensionnables, et le `Table` (une
            // NSTableView) refaisait toute sa mise en page a chaque seconde,
            // soit plus de la moitie du CPU de l'app (mesure du 22 decembre).
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("PID").gridColumnAlignment(.trailing)
                    Text("Processus")
                    Text("CPU").gridColumnAlignment(.trailing)
                    Text("Mémoire").gridColumnAlignment(.trailing)
                    Text("Score").gridColumnAlignment(.trailing)
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Divider()
                ForEach(classement) { p in
                    GridRow {
                        // Largeurs minimales : sans elles, les colonnes
                        // bougeaient des que le nombre de chiffres changeait.
                        Text("\(p.pid)").monospacedDigit().foregroundStyle(.secondary)
                            .frame(minWidth: 60, alignment: .trailing)
                        nom(p).frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(format: "%.1f %%", p.cpu)).monospacedDigit()
                            .frame(minWidth: 60, alignment: .trailing)
                        Text("\(p.memMB) Mo").monospacedDigit()
                            .frame(minWidth: 80, alignment: .trailing)
                        Text(String(format: "%.1f", p.score)).monospacedDigit()
                            .frame(minWidth: 50, alignment: .trailing)
                        // Ni bouton ni texte pour un processus protege ou non
                        // possede : le cadenas dans la colonne "Processus" dit
                        // deja pourquoi il n'y a rien a cliquer ici.
                        if p.isProtected || !p.isOwned {
                            Color.clear.frame(width: 1, height: 1)
                        } else {
                            Button("Arrêter") { cibleArret = p }
                                .controlSize(.small)
                                .disabled(pidsEnCours.contains(p.pid))
                        }
                    }
                    // VoiceOver lit la ligne d'un bloc, comme dans le `Table`.
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(minHeight: 240, alignment: .top)

            if let messageArret {
                Text(messageArret)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .confirmationDialog(
            "Arrêter ce processus ?",
            isPresented: Binding(
                get: { cibleArret != nil },
                set: { present in if !present { cibleArret = nil } }
            ),
            titleVisibility: .visible,
            presenting: cibleArret
        ) { cible in
            Button("Arrêter \(cible.name) (PID \(cible.pid))", role: .destructive) {
                lancerArret(cible)
            }
            Button("Annuler", role: .cancel) { cibleArret = nil }
        } message: { cible in
            Text("Envoie un signal d'arrêt à \(cible.name) (PID \(cible.pid)). "
                 + "Si le processus ne répond pas sous 3 secondes, l'arrêt est forcé.")
        }
    }

    private func nom(_ p: ProcessSample) -> some View {
        HStack(spacing: 6) {
            if p.isProtected {
                // Protege, non possede et coupable se cumulent : un processus
                // protege peut parfaitement etre celui qui pese, et
                // appartenir a un autre utilisateur en meme temps.
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .help("Processus protégé : son arrêt casserait la session ou le système")
            }
            if !p.isOwned {
                // Symbole distinct du cadenas "protege" : deux cadenas
                // identiques cote a cote ne se distingueraient qu'au survol
                // (ronde de correction 1).
                Image(systemName: "person.crop.circle.badge.xmark")
                    .foregroundStyle(.secondary)
                    .help("Ce processus ne vous appartient pas")
            }
            if p.guilty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Dépasse les seuils de surcharge")
            }
            Text(p.name).lineLimit(1).truncationMode(.middle)
        }
    }

    /// Lance `KillAction` hors du fil principal : l'escalade eventuelle vers
    /// SIGKILL dort jusqu'a 3 s, et bloquer le fil principal pendant ce
    /// temps figerait toute l'interface.
    private func lancerArret(_ cible: ProcessSample) {
        cibleArret = nil
        messageArret = nil
        pidsEnCours.insert(cible.pid)
        Task {
            let resultat = await Task.detached(priority: .userInitiated) {
                () -> KillAction.Resultat in
                KillAction.reelle().arreter(cible)
            }.value

            // On ne retire que SON PID : un autre arret peut etre en cours
            // sur une autre ligne pendant les 3 s d'attente de celui-ci.
            pidsEnCours.remove(cible.pid)
            messageArret = message(pour: resultat, cible: cible)
        }
    }

    /// Les refus ont leur texte dans `KillAction.Refus.message(pid:)`,
    /// partage avec la desinstallation ; seule l'issue d'un arret reussi est
    /// propre a cette liste.
    private func message(pour resultat: KillAction.Resultat, cible: ProcessSample) -> String {
        switch resultat {
        case .arrete(let force):
            return force
                ? "\(cible.name) (PID \(cible.pid)) a été arrêté de force."
                : "\(cible.name) (PID \(cible.pid)) a été arrêté."
        case .refuse(let refus):
            return refus.message(pid: cible.pid)
        }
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

/// Le selecteur de tri, dans sa propre vue : il ne depend que de `cle`, donc
/// SwiftUI ne le reconstruit plus a chaque instantane. Reconstruit chaque
/// seconde, le `Picker` segmente laissait derriere lui des registres de suivi
/// que SwiftUI ne liberait jamais (macOS 26) : la memoire montait d'environ
/// 1 Mo toutes les cinq minutes et chaque rafraichissement coutait un peu plus
/// que le precedent (mesure du 22 decembre).
private struct ChoixCle: View {
    @Binding var cle: ProcessListView.Cle

    var body: some View {
        Picker("Trier par", selection: $cle) {
            ForEach(ProcessListView.Cle.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 260)
    }
}
