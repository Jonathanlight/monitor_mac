import MonitorApp
import MonitorCore
import SwiftUI

/// La barre d'actions : trois boutons, et une phrase pour celui qui n'existera pas.
///
/// Les capteurs sont sortis de ce jalon (revue du 18 aout 2026, posterieure au
/// brief) : leur seul mecanisme viable exige une redirection shell dans une
/// commande elevee, ce que la contrainte de securite de la spec 7 interdit —
/// et cette contrainte protege l'execution en root, elle ne s'assouplit pas
/// pour une fonction d'affichage. Cette barre ne porte donc que trois
/// boutons, pas quatre.
///
/// Chaque action destructrice se confirme, en nommant ce qu'elle fait ET ce
/// qu'elle ne fait pas (spec 16.8) : la confusion memoire/disque est le
/// risque nomme en tete de ce jalon, et un bouton qui la laisserait planer
/// serait aussi trompeur que le zero qu'il ne faut jamais afficher a la
/// place d'une mesure absente.
///
/// Toute logique dangereuse vit dans `MonitorApp` (`CacheCleaner`,
/// `PrivilegedRunner`) ; cette vue ne fait qu'orchestrer boutons,
/// confirmations et fils d'execution.
struct ActionBarView: View {
    private let nettoyeur: CacheCleaner
    private let executeur: PrivilegedRunner

    /// `nil` tant que la mesure n'a pas eu lieu ou a echoue : une mesure
    /// absente ne doit jamais s'afficher comme un zero.
    @State private var espaceRecuperable: Int64?
    @State private var mesureEnCours = false

    @State private var confirmationPurge = false
    @State private var confirmationVidage = false

    @State private var purgeEnCours = false
    @State private var vidageEnCours = false

    @State private var messageErreur: String?
    @State private var messageSucces: String?

    init(nettoyeur: CacheCleaner = CacheCleaner(),
         executeur: PrivilegedRunner = PrivilegedRunner()) {
        self.nettoyeur = nettoyeur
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

                Button(libelleBoutonVidage) { confirmationVidage = true }
                    .disabled(!boutonVidageActif || vidageEnCours)
                    .confirmationDialog(
                        "Vider les caches ?",
                        isPresented: $confirmationVidage,
                        titleVisibility: .visible
                    ) {
                        Button("Vider", role: .destructive) { lancerVidage() }
                        Button("Annuler", role: .cancel) {}
                    } message: {
                        Text(nettoyeur.explication)
                    }

                if mesureEnCours || purgeEnCours || vidageEnCours {
                    ProgressView().controlSize(.small)
                }

                Spacer()
            }

            // Le swap n'a pas de bouton, et ce n'est pas un oubli (spec
            // 16.8) : macOS n'offre aucun moyen supporte de le liberer. Un
            // bouton qui ne liberait rien serait exactement le mensonge que
            // ce projet passe son temps a traquer.
            Text("SWAP : macOS n'offre aucun moyen supporté de libérer le swap. "
                 + "Seule la baisse de la pression mémoire y contribue, et le "
                 + "swap déjà alloué ne rétrécit généralement qu'au redémarrage.")
                .font(.caption)
                .foregroundStyle(.secondary)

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
        .task { await mesurerEspace() }
    }

    /// Desactive tant que la mesure est absente ou nulle : proposer de
    /// supprimer zero octet est un bouton qui ment.
    private var boutonVidageActif: Bool {
        guard let espaceRecuperable else { return false }
        return espaceRecuperable > 0
    }

    private var libelleBoutonVidage: String {
        guard let espaceRecuperable else { return "Vider les caches" }
        return "Vider les caches (\(formate(espaceRecuperable)))"
    }

    private func formate(_ octets: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: octets, countStyle: .file)
    }

    /// Mesure hors du fil principal (spec : parcourir `~/Library/Caches` peut
    /// prendre plusieurs secondes) ; seule l'affectation au retour touche
    /// l'etat publie.
    private func mesurerEspace() async {
        mesureEnCours = true
        let nettoyeur = self.nettoyeur
        let mesure = await Task.detached(priority: .utility) {
            nettoyeur.espaceDisqueRecuperable()
        }.value
        espaceRecuperable = mesure
        mesureEnCours = false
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

    private func lancerVidage() {
        messageErreur = nil
        messageSucces = nil
        vidageEnCours = true
        let nettoyeur = self.nettoyeur
        Task {
            let resultat = await Task.detached(priority: .userInitiated) {
                () -> Result<Int64, Error> in
                do { return .success(try nettoyeur.vider()) }
                catch { return .failure(error) }
            }.value

            switch resultat {
            case .success(let liberes):
                messageSucces = "Caches vidés : \(formate(liberes)) libérés."
            case .failure(let erreur):
                messageErreur = "Échec du vidage des caches : \(erreur)."
            }

            // La mesure affichee doit refleter ce qui reste, pas ce qui
            // existait avant l'action.
            await mesurerEspace()
            vidageEnCours = false
        }
    }
}
