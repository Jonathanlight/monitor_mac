import MonitorApp
import MonitorCore
import SwiftUI

/// `ForEach` exige des lignes identifiables. Le PID est unique a l'interieur d'un
/// instantane, ce qui suffit ici — la conformance vit dans la couche vue plutot
/// que dans le contrat, parce que c'est une exigence de SwiftUI, pas du modele.
extension ProcessSample: Identifiable {
    public var id: Int32 { pid }
}

/// L'onglet Surveillance : la seule vue qui observe le `Sampler`.
///
/// Elle calcule la presentation une fois par tour et la passe, en valeur, a
/// la vue du theme : aucun autre observateur du `Sampler` (chaque
/// observateur de plus recalcule une vue a chaque seconde). Elle pose aussi
/// les dialogues partages d'arret et de purge, que chaque theme declenche
/// avec son propre bouton sans en reprendre ni la logique ni les textes
/// (spec §5.2) ; l'etat de ces actions vit dans `EtatSurveillance`, cree par
/// l'`App`, et survit donc aux changements de theme.
struct SurveillanceView: View {
    @ObservedObject var sampler: Sampler
    @ObservedObject var etat: EtatSurveillance

    @Environment(\.reglagesApparence) private var reglages
    @Environment(\.palette) private var palette

    var body: some View {
        // `nil` avant le premier instantane : les compteurs CPU ont besoin
        // d'une reference precedente, il n'y a rien a montrer avant.
        let presentation = sampler.latest.map {
            PresentationSurveillance(snapshot: $0, historiques: sampler.historiques, tri: etat.tri,
                                     erreur: sampler.lastError, maintenant: Date())
        }
        VStack(spacing: 0) {
            switch reglages.theme {
            case .cartesSombres:
                SurveillanceCartes(presentation: presentation, etat: etat)
            case .clairEpure:
                SurveillanceClair(presentation: presentation, etat: etat)
            // Provisoire : C recoit sa Surveillance a la Tache 8 ; d'ici la,
            // elle montre celle de B.
            case .consoleNeon:
                SurveillanceClair(presentation: presentation, etat: etat)
            }

            // Sans instantane, la presentation n'existe pas et ne peut donc
            // pas porter le bandeau d'echec : une premiere mesure qui echoue
            // doit se dire, pas laisser le squelette attendre en silence.
            if presentation == nil, let erreur = sampler.lastError {
                Label("Dernière mesure en échec : \(erreur)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(palette.tendu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .confirmationDialog(
            "Arrêter ce processus ?",
            isPresented: Binding(
                get: { etat.cibleArret != nil },
                set: { present in if !present { etat.cibleArret = nil } }
            ),
            titleVisibility: .visible,
            presenting: etat.cibleArret
        ) { cible in
            Button("Arrêter \(cible.name) (PID \(cible.pid))", role: .destructive) {
                Task { await etat.lancerArret(cible) }
            }
            Button("Annuler", role: .cancel) { etat.cibleArret = nil }
        } message: { cible in
            Text("Envoie un signal d'arrêt à \(cible.name) (PID \(cible.pid)). "
                 + "Si le processus ne répond pas sous 3 secondes, l'arrêt est forcé.")
        }
        // Second dialogue sur une autre vue : deux `confirmationDialog`
        // enchaines sur la meme vue ne sont pas garantis de s'ouvrir tous
        // les deux.
        .background {
            Color.clear
                .confirmationDialog(
                    "Libérer la mémoire ?",
                    isPresented: $etat.confirmationPurge,
                    titleVisibility: .visible
                ) {
                    Button("Libérer") { Task { await etat.lancerPurge() } }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    Text(PrivilegedRunner.Commande.purge.explication)
                }
        }
    }
}
