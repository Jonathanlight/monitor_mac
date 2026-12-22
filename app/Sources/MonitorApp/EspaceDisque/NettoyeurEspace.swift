import Foundation

public struct EspaceVolume: Equatable, Sendable {
    public let libre: Int64
    public let total: Int64

    public init(libre: Int64, total: Int64) {
        self.libre = libre
        self.total = total
    }
}

public enum ResultatNettoyage: Equatable, Sendable {
    /// avant - apres, mesure.
    case rendu(octets: Int64)
    /// Chiffre imprime par docker lui-meme.
    case renduParDocker(octets: Int64)
    /// Outil en echec ou delai depasse ; ce qui a quand meme ete rendu (mesure).
    case echec(message: String, renduMesure: Int64)
}

/// Mesures a blanc et actions de nettoyage. Un montant rendu n'est annonce que
/// s'il a ete mesure (ou imprime par Docker) ; une mesure manquante compte 0
/// pour l'espace rendu, jamais pour un affichage.
public struct NettoyeurEspace: Sendable {
    private let executeur: ExecuteurOutil
    private let mesureur: MesureurOccupe
    private let suppresseur: SuppresseurContenu
    private let home: URL

    public init(executeur: ExecuteurOutil = ExecuteurOutilSysteme(),
                mesureur: MesureurOccupe = MesureurOccupe(),
                suppresseur: SuppresseurContenu = SuppresseurContenu(),
                home: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.executeur = executeur
        self.mesureur = mesureur
        self.suppresseur = suppresseur
        self.home = home
    }

    /// Au moins une racine existe, l'outil requis est installe, et (docker)
    /// le demon repond.
    public func estProposable(_ e: Emplacement) -> Bool {
        let fm = FileManager.default
        guard e.racines.contains(where: { (try? fm.attributesOfItem(atPath: $0.path)) != nil }) else {
            return false
        }
        if let requis = e.outilRequis, !executeur.estInstalle(requis) { return false }
        if case .outil(.dockerPrune) = e.action {
            guard let info = executeur.executer(.dockerInfo), info.reussi else { return false }
        }
        return true
    }

    public func occupe(_ e: Emplacement) -> MesureOccupe {
        mesureur.mesurer(racines: e.racines, exclusions: e.exclusions)
    }

    /// nil = pas de mesure a blanc pour cette entree, ou mesure a blanc en echec.
    public func recuperable(_ e: Emplacement) -> Int64? {
        guard let source = e.aBlanc else { return nil }
        switch source {
        case .simulateurs:
            guard let racine = e.racines.first,
                  let s = executeur.executer(.simctlListeIndisponibles), s.reussi else { return nil }
            let dossiers = SortiesOutils.dossiersSimulateurs(json: Data(s.sortie.utf8), racine: racine)
            if dossiers.isEmpty { return 0 }
            var total: Int64 = 0
            for dossier in dossiers {
                // Une mesure manquante rend toute la somme inconnue, jamais 0.
                guard case .octets(let n) = mesureur.mesurer(racines: [dossier], exclusions: []) else {
                    return nil
                }
                total += n
            }
            return total
        case .docker:
            guard let s = executeur.executer(.dockerDf), s.reussi else { return nil }
            return SortiesOutils.recuperableDocker(df: s.sortie)
        case .brew:
            guard let s = executeur.executer(.brewABlanc), s.reussi else { return nil }
            return SortiesOutils.recuperableBrew(aBlanc: s.sortie)
        }
    }

    public func nettoyer(_ e: Emplacement) throws -> ResultatNettoyage {
        switch e.action {
        case .afficherDansFinder:
            preconditionFailure("afficherDansFinder passe par NSWorkspace, jamais par le nettoyeur")
        case .supprimerContenu:
            return .rendu(octets: try suppresseur.vider(racines: e.racines, exclusions: e.exclusions))
        case .outil(let commande):
            let avant = occupe(e)
            let sortie = executeur.executer(commande)
            let rendu = renduMesure(avant: avant, apres: occupe(e))
            guard let sortie else {
                return .echec(message: "\(commande.executable) est introuvable.", renduMesure: rendu)
            }
            let nom = ([commande.executable] + commande.arguments).joined(separator: " ")
            if sortie.delaiDepasse {
                return .echec(message: "\(nom) n'a pas répondu à temps.", renduMesure: rendu)
            }
            if sortie.statut != 0 {
                return .echec(message: "\(nom) a échoué (statut \(sortie.statut)).", renduMesure: rendu)
            }
            if commande == .dockerPrune {
                return .renduParDocker(octets: SortiesOutils.rendParDocker(prune: sortie.sortie) ?? 0)
            }
            return .rendu(octets: rendu)
        }
    }

    public func espaceVolume() -> EspaceVolume? {
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                         .volumeTotalCapacityKey]),
              let libre = v.volumeAvailableCapacityForImportantUsage,
              let total = v.volumeTotalCapacity else { return nil }
        return EspaceVolume(libre: libre, total: Int64(total))
    }

    /// Espace rendu, par defaut 0 : seule une paire de mesures exploitables
    /// (ou une racine disparue apres l'action) permet d'annoncer un montant.
    private func renduMesure(avant: MesureOccupe, apres: MesureOccupe) -> Int64 {
        guard case .octets(let a) = avant else { return 0 }
        switch apres {
        case .octets(let b): return max(0, a - b)
        case .absent: return a
        case .accesRefuse, .illisible: return 0
        }
    }
}
