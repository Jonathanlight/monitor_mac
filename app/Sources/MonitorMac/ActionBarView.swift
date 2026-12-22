import MonitorApp
import MonitorCore
import SwiftUI

/// La barre d'actions : une seule action, « Libérer la mémoire ».
///
/// Elle en portait deux : le vidage des caches a rejoint l'onglet Espace
/// disque (spec 2026-12-22 §8.3), qui mesure chaque emplacement, dit ce qui
/// part et ce qui reste, et confirme au cas par cas. Un bouton unique sur
/// `~/Library/Caches` n'avait plus sa place a cote.
///
/// Les capteurs sont sortis de ce jalon (revue du 18 aout 2026, posterieure au
/// brief) : leur seul mecanisme viable exige une redirection shell dans une
/// commande elevee, ce que la contrainte de securite de la spec 7 interdit.
///
/// La phrase expliquant l'absence de bouton pour le swap vit dans
/// `GaugesView`, sous la jauge SWAP qu'elle explique.
///
/// L'action destructrice se confirme, en nommant ce qu'elle fait ET ce
/// qu'elle ne fait pas (spec 16.8) : la confusion memoire/disque est le
/// risque nomme en tete de ce jalon.
///
/// Toute logique dangereuse vit dans `MonitorApp` (`PrivilegedRunner`) ; cette
/// vue ne fait qu'orchestrer bouton, confirmation et fil d'execution.
struct ActionBarView: View {
    private let executeur: PrivilegedRunner

    @State private var confirmationPurge = false
    @State private var purgeEnCours = false

    @State private var messageErreur: String?
    @State private var messageSucces: String?

    init(executeur: PrivilegedRunner = PrivilegedRunner()) {
        self.executeur = executeur
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button("Libérer la mémoire") { confirmationPurge = true }
                    .disabled(purgeEnCours)
                    .confirmationDialog(
                        "Libérer la mémoire ?",
                        isPresented: $confirmationPurge,
                        titleVisibility: .visible
                    ) {
                        Button("Libérer") { lancerPurge() }
                        Button("Annuler", role: .cancel) {}
                    } message: {
                        Text(PrivilegedRunner.Commande.purge.explication)
                    }

                if purgeEnCours {
                    ProgressView().controlSize(.small)
                }

                Spacer()
            }

            if let messageErreur {
                Text(messageErreur)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let messageSucces {
                Text(messageSucces)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
    }

    private func lancerPurge() {
        messageErreur = nil
        messageSucces = nil
        purgeEnCours = true
        let executeur = self.executeur
        Task {
            let resultat = await Task.detached(priority: .userInitiated) {
                () -> Result<Void, PrivilegedRunner.EchecDElevation> in
                do {
                    _ = try executeur.executer(.purge)
                    return .success(())
                } catch let echec as PrivilegedRunner.EchecDElevation {
                    return .failure(echec)
                } catch {
                    return .failure(.echecCommande(statut: -1))
                }
            }.value

            purgeEnCours = false
            switch resultat {
            case .success:
                messageSucces = "Mémoire libérée."
            case .failure(.annuleParUtilisateur):
                // L'utilisateur vient de choisir d'annuler : ce n'est pas un
                // echec, et lui repondre « echec » serait absurde.
                break
            case .failure(.delaiDepasse):
                messageErreur = "La libération de la mémoire n'a pas répondu à temps."
            case .failure(.echecCommande(let statut)):
                messageErreur = "Échec de la libération de la mémoire (statut \(statut))."
            }
        }
    }
}
