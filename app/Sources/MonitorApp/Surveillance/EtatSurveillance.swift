import Foundation
import MonitorCore

/// L'etat des actions de la Surveillance (arret d'un processus, liberation de
/// la memoire), sorti des vues pour deux raisons : il se teste sans interface,
/// et il survit aux changements de theme, puisque c'est l'`App` qui le cree.
@MainActor
public final class EtatSurveillance: ObservableObject {
    @Published public var tri: CleTri = .score
    @Published public var mesureCourbe: MesureJauge = .cpu
    /// Cible d'une confirmation d'arret en cours ; `nil` tant qu'aucun clic
    /// n'a ouvert le dialogue.
    @Published public var cibleArret: ProcessSample?
    @Published public var confirmationPurge = false

    /// PID en cours d'arret : verrouille sa ligne seule, pas toute la table
    /// (l'attente entre SIGTERM et SIGKILL dure jusqu'a 3 s). Un ensemble,
    /// pas un simple optionnel : deux arrets peuvent se recouvrir dans le
    /// temps, et un slot unique deverrouillerait la ligne de l'un quand
    /// l'autre termine.
    @Published public private(set) var pidsEnCours: Set<Int32> = []
    @Published public private(set) var messageArret: String?
    @Published public private(set) var purgeEnCours = false
    @Published public private(set) var messagePurgeErreur: String?
    @Published public private(set) var messagePurgeSucces: String?

    private let arreter: @Sendable (ProcessSample) -> KillAction.Resultat
    private let purger: @Sendable () throws -> Void

    public init(
        arreter: @escaping @Sendable (ProcessSample) -> KillAction.Resultat = {
            KillAction.reelle().arreter($0)
        },
        purger: @escaping @Sendable () throws -> Void = {
            _ = try PrivilegedRunner().executer(.purge)
        }
    ) {
        self.arreter = arreter
        self.purger = purger
    }

    /// Lance l'arret hors du fil principal : l'escalade eventuelle vers
    /// SIGKILL dort jusqu'a 3 s, et bloquer le fil principal figerait
    /// toute l'interface.
    public func lancerArret(_ cible: ProcessSample) async {
        cibleArret = nil
        messageArret = nil
        pidsEnCours.insert(cible.pid)
        let arreter = self.arreter
        let resultat = await Task.detached(priority: .userInitiated) {
            arreter(cible)
        }.value

        // On ne retire que SON PID : un autre arret peut etre en cours
        // sur une autre ligne pendant les 3 s d'attente de celui-ci.
        pidsEnCours.remove(cible.pid)
        messageArret = Self.message(pour: resultat, cible: cible)
    }

    public func lancerPurge() async {
        messagePurgeErreur = nil
        messagePurgeSucces = nil
        purgeEnCours = true
        let purger = self.purger
        let resultat = await Task.detached(priority: .userInitiated) {
            () -> Result<Void, PrivilegedRunner.EchecDElevation> in
            do {
                try purger()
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
            messagePurgeSucces = tr("Mémoire libérée.", "Memory freed up.")
        case .failure(.annuleParUtilisateur):
            // L'utilisateur vient de choisir d'annuler : ce n'est pas un
            // echec, et lui repondre « echec » serait absurde.
            break
        case .failure(.delaiDepasse):
            messagePurgeErreur = tr("La libération de la mémoire n'a pas répondu à temps.",
                                    "Freeing up memory didn’t respond in time.")
        case .failure(.echecCommande(let statut)):
            messagePurgeErreur = tr("Échec de la libération de la mémoire (statut \(statut)).",
                                    "Couldn’t free up memory (status \(statut)).")
        }
    }

    /// Les refus ont leur texte dans `KillAction.Refus.message(pid:)`,
    /// partage avec la desinstallation ; seule l'issue d'un arret reussi est
    /// propre a cette liste.
    private static func message(pour resultat: KillAction.Resultat, cible: ProcessSample) -> String {
        switch resultat {
        case .arrete(let force):
            return force
                ? tr("\(cible.name) (PID \(cible.pid)) a été arrêté de force.",
                     "\(cible.name) (PID \(cible.pid)) was force-stopped.")
                : tr("\(cible.name) (PID \(cible.pid)) a été arrêté.",
                     "\(cible.name) (PID \(cible.pid)) was stopped.")
        case .refuse(let refus):
            return refus.message(pid: cible.pid)
        }
    }
}
