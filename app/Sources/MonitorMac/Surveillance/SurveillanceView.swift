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
    @Environment(\.langue) private var langue

    var body: some View {
        // `nil` avant le premier instantane : les compteurs CPU ont besoin
        // d'une reference precedente, il n'y a rien a montrer avant.
        let presentation = sampler.latest.map {
            PresentationSurveillance(snapshot: $0, historiques: sampler.historiques, tri: etat.tri,
                                     erreur: sampler.lastError, maintenant: Date())
        }
        // Sans instantane, la presentation n'existe pas et ne peut donc pas
        // porter le bandeau d'echec : chaque theme le montre alors seul,
        // au-dessus de son squelette, dans son propre style.
        let echecSansMesure = presentation == nil
            ? sampler.lastError.map(PresentationSurveillance.texteEchec) : nil
        Group {
            switch reglages.theme {
            case .cartesSombres:
                SurveillanceCartes(presentation: presentation, echecSansMesure: echecSansMesure, etat: etat)
            case .clairEpure:
                SurveillanceClair(presentation: presentation, echecSansMesure: echecSansMesure, etat: etat)
            case .consoleNeon:
                SurveillanceConsole(presentation: presentation, echecSansMesure: echecSansMesure, etat: etat)
            }
        }
        // Recreee au changement de langue, sous l'etat garde ici.
        .id(langue)
        .confirmationDialog(
            tr("Arrêter ce processus ?", "Stop this process?"),
            isPresented: Binding(
                get: { etat.cibleArret != nil },
                set: { present in if !present { etat.cibleArret = nil } }
            ),
            titleVisibility: .visible,
            presenting: etat.cibleArret
        ) { cible in
            Button(tr("Arrêter \(cible.name) (PID \(cible.pid))", "Stop \(cible.name) (PID \(cible.pid))"),
                   role: .destructive) {
                Task { await etat.lancerArret(cible) }
            }
            Button(tr("Annuler", "Cancel"), role: .cancel) { etat.cibleArret = nil }
        } message: { cible in
            Text(tr("Envoie un signal d'arrêt à \(cible.name) (PID \(cible.pid)). "
                    + "Si le processus ne répond pas sous 3 secondes, l'arrêt est forcé.",
                    "Sends a stop signal to \(cible.name) (PID \(cible.pid)). "
                    + "If the process doesn’t respond within 3 seconds, it is force-stopped."))
        }
        // Second dialogue sur une autre vue : deux `confirmationDialog`
        // enchaines sur la meme vue ne sont pas garantis de s'ouvrir tous
        // les deux.
        .background {
            Color.clear
                .confirmationDialog(
                    tr("Libérer la mémoire ?", "Free up memory?"),
                    isPresented: $etat.confirmationPurge,
                    titleVisibility: .visible
                ) {
                    Button(tr("Libérer", "Free Up")) { Task { await etat.lancerPurge() } }
                    Button(tr("Annuler", "Cancel"), role: .cancel) {}
                } message: {
                    Text(PrivilegedRunner.Commande.purge.explication)
                }
        }
    }
}
