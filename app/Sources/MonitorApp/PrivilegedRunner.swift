import Foundation
import MonitorCore

/// Execute une commande avec les droits administrateur, apres authentification.
///
/// `osascript … with administrator privileges` declenche le dialogue natif de
/// macOS, qui accepte Touch ID. L'invite n'apparait qu'au moment de l'action.
///
/// **La contrainte de securite de la spec 7 est structurelle ici, pas
/// documentaire.** Les commandes elevees sont une enumeration fermee de
/// constantes : il n'existe aucun chemin de code par lequel un nom de
/// processus, un PID ou une saisie quelconque puisse entrer dans la chaine
/// passee a `osascript`. Un nom de processus est une donnee non maitrisee ;
/// l'y injecter ouvrirait une execution de commande arbitraire avec les droits
/// administrateur. C'est pour cela que `executer` prend une `Commande` et non
/// une `String`.
public struct PrivilegedRunner: Sendable {

    public enum Commande: CaseIterable, Sendable {
        case purge

        /// Constante, sans aucune interpolation. Tout ajout a cette liste doit
        /// le rester : le test `testLesCommandesSontDesConstantes` le verifie.
        public var ligneDeCommande: String {
            switch self {
            case .purge: return "/usr/sbin/purge"
            }
        }

        public var explication: String {
            switch self {
            case .purge:
                return "Vide le cache disque et les pages inactives. "
                     + "Demande votre mot de passe administrateur."
            }
        }
    }

    private let executeur: @Sendable (String) throws -> String

    public init(executeur: @escaping @Sendable (String) throws -> String = PrivilegedRunner.parOsascript) {
        self.executeur = executeur
    }

    @discardableResult
    public func executer(_ commande: Commande) throws -> String {
        try executeur(commande.ligneDeCommande)
    }

    public struct EchecDElevation: Error {}

    /// L'executeur reel. `ligne` ne vient jamais que de `Commande`.
    @Sendable
    public static func parOsascript(_ ligne: String) throws -> String {
        let script = "do shell script \"\(ligne)\" with administrator privileges"
        guard let data = GuardedProcess.run(executable: "/usr/bin/osascript",
                                            arguments: ["-e", script],
                                            softTimeout: 120, hardTimeout: 125),
              let texte = String(data: data, encoding: .utf8)
        else { throw EchecDElevation() }
        return texte
    }
}
