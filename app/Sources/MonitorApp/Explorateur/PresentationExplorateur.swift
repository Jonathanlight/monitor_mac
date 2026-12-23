import Foundation
import MonitorCore

/// Ce que les trois themes affichent de l'onglet Explorateur, deja mis en forme :
/// textes, etats et regles ecrits une fois ici. Copie ses valeurs hors du modele
/// (aucune reference gardee) ; ne touche pas au disque.
public struct PresentationExplorateur: Equatable, Sendable {

    public enum Phase: Equatable, Sendable {
        case accueil
        /// `fraction` : dossiers termines / total ; nil tant que le total est inconnu.
        case enCours(avancement: String, fraction: Double?)
        case arretee
        case terminee
    }

    public struct ElementAriane: Equatable, Sendable, Identifiable {
        public let id: String
        public let nom: String
        public let courant: Bool
    }

    public struct ReconnaissanceAffichee: Equatable, Sendable {
        public let titre: String
        public let explication: String
    }

    /// Nature du texte de taille, pour l'habiller sans relire le texte.
    public enum NatureTaille: Equatable, Sendable {
        /// Mesuree en octets (« X » ou « ≥ X »).
        case octets
        /// « Mesure en cours… ».
        case enMesure
        /// « Accès refusé par macOS ».
        case refusee
        /// Ni nombre ni refus : « Taille inconnue », « Non mesuré », stockage en ligne.
        case sansMesure
    }

    public struct LigneNoeud: Equatable, Sendable, Identifiable {
        public let id: String
        public let genre: GenreNoeud
        public let nom: String
        public let taille: String
        public let natureTaille: NatureTaille
        /// Marque « incomplet » a cote de la taille (jamais pour un element non mesure).
        public let incomplet: Bool
        /// Taille / plus gros enfant *mesure* ; nil si l'enfant n'est pas mesure en octets.
        public let fractionBarre: Double?
        public let navigable: Bool
        public let reconnaissance: ReconnaissanceAffichee?
        public let message: String?
    }

    public enum PolitiqueAffichee: Equatable, Sendable {
        case corbeille
        case gereParCatalogue
        case afficherSeulement(raison: String)
    }

    public struct SelectionExplorateur: Equatable, Sendable {
        public let nom: String
        public let taille: String
        /// Pour habiller la taille comme dans les lignes (un refus n'est pas un chiffre).
        public let natureTaille: NatureTaille
        public let politique: PolitiqueAffichee
        public let titreConfirmation: String
    }

    public struct LigneNodeModules: Equatable, Sendable, Identifiable {
        public let id: String
        /// Chemin du projet relatif a la racine d'analyse.
        public let projet: String
        public let taille: String
        public let complet: Bool
        public let titreConfirmation: String
    }

    /// Donnees affichees par la feuille des `node_modules`.
    public struct FeuilleNodeModules: Equatable, Sendable {
        public let lignes: [LigneNodeModules]
        /// Total des `node_modules` complets, sans « ≥ ».
        public let total: String
        public let titreToutConfirmation: String
        /// « Tout mettre a la Corbeille » n'a un sens que s'il y a un dossier complet.
        public let toutActif: Bool
        public let message: String?
    }

    public let phase: Phase
    public let filAriane: [ElementAriane]
    public let boutonNodeModules: String?
    public let lignes: [LigneNoeud]
    public let messageDossier: String?
    public let selection: SelectionExplorateur?
    public let feuilleNodeModules: FeuilleNodeModules

    @MainActor
    public init(modele: ExplorateurModele, selection: String?) {
        self.init(phase: modele.phase, racine: modele.racine, chemin: modele.chemin,
                  messages: modele.messages, nodeModules: modele.nodeModules,
                  messageNodeModules: modele.messageNodeModules, selection: selection,
                  action: { modele.action(pour: $0) },
                  reconnaissance: { modele.reconnaissance(pour: $0) })
    }

    /// Coeur pur : les decisions du modele (politique, reconnaissance) arrivent par fermetures.
    init(phase: ExplorateurModele.Phase, racine: Noeud?, chemin: [String], messages: [String: String],
         nodeModules: [DossierNodeModules], messageNodeModules: String?, selection: String?,
         action: (Noeud) -> ActionPermise, reconnaissance: (Noeud) -> Reconnaissance?) {
        let courant = racine?.descendant(chemin: chemin)
        let enfants = courant?.enfants ?? []

        switch phase {
        case .accueil: self.phase = .accueil
        case let .enCours(termines, total, dossier):
            self.phase = .enCours(avancement: "\(termines)/\(total) · \(dossier)",
                                  fraction: total > 0 ? Double(termines) / Double(total) : nil)
        case .arrete: self.phase = .arretee
        case .termine: self.phase = .terminee
        }

        // Fil d'Ariane : « ~ » puis les dossiers du chemin, resolus depuis la racine.
        var elements = [ElementAriane(id: racine?.id ?? "~", nom: "~", courant: chemin.isEmpty)]
        var noeud = racine
        for (index, id) in chemin.enumerated() {
            guard let enfant = noeud?.enfants.first(where: { $0.id == id }) else { break }
            elements.append(ElementAriane(id: enfant.id, nom: enfant.nom, courant: index == chemin.count - 1))
            noeud = enfant
        }
        filAriane = elements

        let complets = nodeModules.filter(\.complet)
        let totalJetable = complets.reduce(0) { $0 + $1.taille }
        boutonNodeModules = !nodeModules.isEmpty && (phase == .termine || phase == .arrete)
            ? AffichageTaille.libelleNodeModules(nombre: nodeModules.count, octets: totalJetable,
                                                 complets: complets.count)
            : nil

        let plusGros = enfants.filter(Self.estMesure).map(\.taille).max() ?? 0
        lignes = enfants.map { enfant in
            let reco = reconnaissance(enfant)
            let mesure = Self.estMesure(enfant)
            return LigneNoeud(
                id: enfant.id, genre: enfant.genre, nom: enfant.nom,
                taille: AffichageTaille.texte(pour: enfant),
                natureTaille: Self.nature(enfant),
                incomplet: enfant.etat == .incomplet && !AffichageTaille.estNonMesure(enfant),
                fractionBarre: mesure && plusGros > 0 && enfant.taille > 0
                    ? Double(enfant.taille) / Double(plusGros) : nil,
                navigable: enfant.estNavigable,
                reconnaissance: reco.map { ReconnaissanceAffichee(titre: $0.etiquette, explication: $0.explication) },
                message: messages[enfant.id])
        }
        messageDossier = courant.flatMap { messages[$0.id] }

        if let choisi = selection.flatMap({ id in enfants.first { $0.id == id } }) {
            let politique: PolitiqueAffichee
            switch action(choisi) {
            case .corbeille: politique = .corbeille
            case .gereParCatalogue: politique = .gereParCatalogue
            case .afficherSeulement(let raison): politique = .afficherSeulement(raison: raison.explication)
            }
            let detail = AffichageTaille.estNonMesure(choisi) ? tr("taille inconnue", "size unknown") : AffichageTaille.texte(pour: choisi)
            self.selection = SelectionExplorateur(
                nom: choisi.nom, taille: AffichageTaille.texte(pour: choisi), natureTaille: Self.nature(choisi),
                politique: politique,
                titreConfirmation: tr("Mettre « \(choisi.nom) » (\(detail)) à la Corbeille ?",
                                      "Move “\(choisi.nom)” (\(detail)) to the Trash?"))
        } else {
            self.selection = nil
        }

        feuilleNodeModules = FeuilleNodeModules(
            lignes: nodeModules.map { dossier in
                let taille = AffichageTaille.texte(pour: dossier)
                return LigneNodeModules(
                    id: dossier.id,
                    projet: AffichageTaille.cheminProjet(id: dossier.id, racineId: racine?.id),
                    taille: taille, complet: dossier.complet,
                    titreConfirmation: tr("Mettre ce node_modules (\(taille)) à la Corbeille ?",
                                          "Move this node_modules (\(taille)) to the Trash?"))
            },
            total: AffichageTaille.texte(octets: totalJetable),
            titreToutConfirmation: AffichageTaille.titreTout(nombre: complets.count, octets: totalJetable),
            toutActif: !complets.isEmpty,
            message: messageNodeModules)
    }

    private static func nature(_ noeud: Noeud) -> NatureTaille {
        switch noeud.etat {
        case .enCours: return .enMesure
        case .accesRefuse: return .refusee
        case .illisible: return .sansMesure
        case .complet, .incomplet: return estMesure(noeud) ? .octets : .sansMesure
        }
    }

    /// Mesure en octets : ni en cours, ni refuse, ni illisible, ni nuage, ni jamais demarre.
    private static func estMesure(_ noeud: Noeud) -> Bool {
        (noeud.etat == .complet || noeud.etat == .incomplet)
            && noeud.genre != .nuage && !AffichageTaille.estNonMesure(noeud)
    }
}
