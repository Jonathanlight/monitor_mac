import Foundation
import MonitorCore

/// Execute une commande avec les droits administrateur, apres authentification.
///
/// `osascript … with administrator privileges` declenche le dialogue natif de
/// macOS, qui accepte Touch ID. L'invite n'apparait qu'au moment de l'action.
///
/// **La contrainte de securite de la spec 7 est structurelle ici, pas
/// documentaire.** `executer` ne prend qu'une `Commande`, une enumeration
/// fermee sans valeur associee : aucune donnee externe (nom de processus,
/// PID, saisie quelconque) ne peut entrer dans la chaine passee a
/// `osascript` par cette voie. Le puits reel, `parOsascript`, est prive a ce
/// fichier : rien en dehors — pas meme `MonitorMac`, qui ne voit que ce type
/// public et son enumeration fermee — ne peut l'appeler avec une chaine
/// arbitraire.
public struct PrivilegedRunner: Sendable {

    public enum Commande: CaseIterable, Sendable {
        case purge

        /// Constante, sans aucune interpolation. Tout ajout a cette liste doit
        /// rester dans la liste blanche `estUneLigneSure` : le test
        /// `testLesCommandesSontDesConstantes` le verifie sur chaque cas.
        public var ligneDeCommande: String {
            switch self {
            case .purge: return "/usr/sbin/purge"
            }
        }

        /// `purge` libere de la **memoire** — il evince de la RAM le cache
        /// disque et les pages inactives — et ne rend aucun octet d'espace
        /// disque disponible. Le libelle le dit explicitement pour ne pas
        /// reproduire la confusion disque/memoire que `CacheCleaner` existe
        /// pour eviter (spec 16.8).
        public var explication: String {
            switch self {
            case .purge:
                return tr("Libère la mémoire retenue par le cache disque et les pages inactives. "
                        + "Sans effet sur l'espace disque disponible. "
                        + "Demande votre mot de passe administrateur.",
                          "Frees memory held by the disk cache and inactive pages. "
                        + "Has no effect on available disk space. "
                        + "Asks for your administrator password.")
            }
        }

        /// Liste blanche : chemin absolu, sans argument, sans espace ni
        /// metacaractere de coquille (guillemet, pipe, `&`, `` ` ``, `$`, …).
        ///
        /// Une liste noire ne peut que constater des symptomes deja
        /// construits — une interpolation Swift, par exemple, ne laisse
        /// aucune trace de `\(` dans la chaine resultante, donc chercher
        /// cette sous-chaine ne detecte rien. La liste blanche est un
        /// controle positif : seul un format connu passe. Sert a la fois de
        /// garde d'execution dans `parOsascript`, juste avant la
        /// construction du script AppleScript, et de critere verifie
        /// mecaniquement par le test sur `allCases` : le meme critere sert
        /// de preuve et de protection, au lieu d'etre duplique.
        static func estUneLigneSure(_ ligne: String) -> Bool {
            ligne.range(of: "^/[A-Za-z0-9/._-]+$", options: .regularExpression) != nil
        }
    }

    private let executeur: @Sendable (String) throws -> String

    public init() {
        self.executeur = Self.parOsascript
    }

    public init(executeur: @escaping @Sendable (String) throws -> String) {
        self.executeur = executeur
    }

    @discardableResult
    public func executer(_ commande: Commande) throws -> String {
        try executeur(commande.ligneDeCommande)
    }

    /// Un dialogue annule n'est pas un echec de la commande : l'interface
    /// doit pouvoir parler juste a quelqu'un qui vient d'appuyer sur Annuler,
    /// plutot que d'afficher « echec » pour trois situations tres
    /// differentes. Meme convention que `KillAction.EnvoiSignal`.
    public enum EchecDElevation: Error, Equatable, Sendable {
        /// L'utilisateur a annule le dialogue ou refuse son mot de passe.
        /// `osascript` rend « User canceled. (-128) » sur son flux d'erreur.
        case annuleParUtilisateur
        /// Ni sortie ni annulation dans les 120 s : la borne souple de
        /// `GuardedProcess` a du envoyer `SIGTERM` — et, s'il l'a ignore, la
        /// borne dure a suivi avec `SIGKILL` cinq secondes plus tard. Le
        /// drapeau `delaiDepasse` se leve des le premier signal, pas seulement
        /// au `SIGKILL`.
        case delaiDepasse
        /// La commande a tourne mais rendu un statut non nul, ou n'a pas pu
        /// etre lancee du tout (statut -1 dans ce dernier cas, ou si la ligne
        /// n'a pas passe la liste blanche).
        case echecCommande(statut: Int32)
    }

    /// Traduit la sortie brute de `GuardedProcess.runDetaille` en echec
    /// classifie, ou en sortie reussie. Fonction pure : testee directement
    /// avec des `SortieDetaillee` construites a la main, sans invoquer de vrai
    /// `osascript` ni demander de privileges.
    static func interpreter(_ sortie: GuardedProcess.SortieDetaillee?) throws -> String {
        guard let sortie else {
            throw EchecDElevation.echecCommande(statut: -1)
        }
        if sortie.delaiDepasse {
            throw EchecDElevation.delaiDepasse
        }
        let erreur = String(data: sortie.erreur, encoding: .utf8) ?? ""
        if erreur.contains("User canceled") {
            throw EchecDElevation.annuleParUtilisateur
        }
        guard sortie.statut == 0 else {
            throw EchecDElevation.echecCommande(statut: sortie.statut)
        }
        return String(data: sortie.donnees, encoding: .utf8) ?? ""
    }

    /// Le puits reel. Prive : aucun symbole en dehors de ce fichier ne peut
    /// l'atteindre avec une chaine arbitraire — en particulier pas
    /// `MonitorMac`, qui depend de `MonitorApp` mais ne voit que l'API
    /// publique de ce type.
    ///
    /// `ligne` ne vient jamais que de `Commande.ligneDeCommande`, deja
    /// couverte par la liste blanche a la compilation. Le garde ci-dessous
    /// est une deuxieme preuve locale et non une confiance a distance dans
    /// l'appelant : le raisonnement de securite reste dans ce fichier au lieu
    /// d'etre maintenu a distance dans un autre membre du type.
    @Sendable
    private static func parOsascript(_ ligne: String) throws -> String {
        guard Commande.estUneLigneSure(ligne) else {
            throw EchecDElevation.echecCommande(statut: -1)
        }
        let script = "do shell script \"\(ligne)\" with administrator privileges"
        let sortie = GuardedProcess.runDetaille(executable: "/usr/bin/osascript",
                                                arguments: ["-e", script],
                                                softTimeout: 120, hardTimeout: 125)
        return try interpreter(sortie)
    }
}
