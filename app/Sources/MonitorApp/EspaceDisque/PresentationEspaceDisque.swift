import Foundation
import MonitorCore

/// Ce que les trois themes affichent de l'onglet Espace disque, deja mis en
/// forme : textes, etats et priorites ecrits une fois ici. Pure : ne lit que ses
/// arguments, ne touche ni au disque ni au modele.
public struct PresentationEspaceDisque: Equatable, Sendable {

    public struct EnteteVolume: Equatable, Sendable {
        public let nom: String
        public let libre: String
        public let total: String
        public let occupe: String
        /// Occupe / total ; nil si le total est inconnu.
        public let fraction: Double?
        /// « Espace du volume inconnu » a la place des chiffres.
        public let inconnu: Bool
        public let note: String?

        /// « X libres sur Y » ; nil si le volume est inconnu.
        public var resume: String? { inconnu ? nil : tr("\(libre) libres sur \(total)", "\(libre) free of \(total)") }
        /// Pourcentage occupe, arrondi par defaut (un disque plein a 99,6 %
        /// ne s'ecrit pas « 100 % »), « < 1 % » pour une occupation non nulle
        /// sous 1 % (jamais un zero pour un disque qui n'est pas vide) ; nil
        /// si le total est inconnu.
        public var pourcentage: String? {
            guard let fraction else { return nil }
            let f = max(0, min(1, fraction))
            // Marge d'arrondi binaire : 0,29 × 100 vaut 28,999… en Double.
            let entier = Int((f * 100 + 1e-9).rounded(.down))
            if entier == 0 && f > 0 { return "< 1 %" }
            return "\(entier) %"
        }
        public static var texteInconnu: String { tr("Espace du volume inconnu", "Volume space unknown") }
    }

    /// Total que le nettoyage des entrees sures liberera, tel que connu.
    public enum TotalRecuperable: Equatable, Sendable {
        case aucun
        /// Une entree est encore en mesure : pas de chiffre provisoire.
        case enMesure
        case exact(String)
        /// Une entree nettoyable n'a pas de quantite connue : « au moins X ».
        case auMoins(String)

        /// Le montant tel qu'il s'ecrit apres « Récupérable repéré » ; nil sans
        /// total (rien de connu) ou pendant la mesure (squelette, pas de chiffre).
        public var montant: String? {
            switch self {
            case .aucun, .enMesure: return nil
            case .exact(let t): return t
            case .auMoins(let t): return tr("au moins \(t)", "at least \(t)")
            }
        }
    }

    public enum TexteTaille: Equatable, Sendable {
        case enMesure
        case octets(String)
        case absent
        case refuse
        case illisible

        /// nil tant que la mesure est en cours.
        public var texte: String? {
            switch self {
            case .enMesure: return nil
            case .octets(let t): return t
            case .absent: return tr("Plus rien à cet emplacement", "Nothing left at this location")
            case .refuse: return tr("Accès refusé par macOS", "Access denied by macOS")
            case .illisible: return tr("Taille inconnue", "Size unknown")
            }
        }
    }

    public enum RisqueAffiche: Equatable, Sendable {
        case sur, aVerifier, lectureSeule

        public var texte: String {
            switch self {
            case .sur: return tr("sûr", "safe")
            case .aVerifier: return tr("à vérifier", "check first")
            case .lectureSeule: return tr("lecture seule", "read-only")
            }
        }
    }

    public enum ActionLigne: Equatable, Sendable {
        case afficher
        case reglages
        case aucune
        case enCours
        case nettoyer(actif: Bool)
    }

    public struct LigneEmplacement: Identifiable, Equatable, Sendable {
        public let id: Emplacement.ID
        public let libelle: String
        public let explication: String
        public let message: String?
        public let statut: StatutNettoyage?
        public let taille: TexteTaille
        /// « récupérable : X », seulement si l'occupe est mesure en octets.
        public let recuperable: String?
        /// Montant seul de la colonne RÉCUP. de la console : tout l'occupe
        /// d'une entree « supprimer le contenu » mesuree et non partielle
        /// (c'est ce qui partira, spec 8.1), le recuperable mesure a blanc
        /// d'un outil ; nil sinon (« -- »). Memes regles que le total en tete.
        public let colonneRecuperable: String?
        /// « une partie seulement ».
        public let partiel: Bool
        public let risque: RisqueAffiche
        /// Taille / plus grosse taille mesuree ; nil si non mesure en octets.
        public let fractionBarre: Double?
        public let action: ActionLigne
        /// Message du dialogue « Nettoyer « libelle » ? ».
        public let messageConfirmation: String
    }

    public let volume: EnteteVolume
    public let recuperable: TotalRecuperable
    /// « mesure a 14 h 32 », ou nil avant la premiere mesure complete.
    public let heureMesure: String?
    public let lignes: [LigneEmplacement]

    public init(lignes: [EspaceDisqueModele.Ligne], volume: EspaceVolume?, noteVolume: String?,
                mesureLe: Date?, peutNettoyer: (Emplacement.ID) -> Bool) {
        self.volume = Self.entete(volume, note: noteVolume)
        self.recuperable = Self.totalRecuperable(lignes)
        self.heureMesure = mesureLe.map(Self.heure)

        let plusGros = lignes.map(\.occupeEnOctets).max() ?? 0
        self.lignes = lignes.map { l in
            var fraction: Double?
            if case .octets(let n)? = l.occupe, plusGros > 0 { fraction = Double(n) / Double(plusGros) }
            return LigneEmplacement(
                id: l.id,
                libelle: l.emplacement.libelle,
                explication: l.emplacement.explication,
                message: l.message,
                statut: l.statut,
                taille: Self.taille(l.occupe),
                recuperable: Self.texteRecuperable(l),
                colonneRecuperable: Self.colonneRecuperable(l),
                partiel: l.emplacement.partiel,
                risque: Self.risque(l.emplacement.risque),
                fractionBarre: fraction,
                action: Self.action(l, peutNettoyer: peutNettoyer),
                messageConfirmation: Self.confirmation(l))
        }
    }

    // MARK: - Volume

    private static let nomVolumeSysteme: String? = {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
    }()
    private static var nomVolume: String { nomVolumeSysteme ?? tr("Disque", "Disk") }

    private static func entete(_ v: EspaceVolume?, note: String?) -> EnteteVolume {
        guard let v, v.total > 0 else {
            return EnteteVolume(nom: nomVolume, libre: "", total: "", occupe: "", fraction: nil,
                                inconnu: true, note: note)
        }
        let occupe = v.total - v.libre
        return EnteteVolume(nom: nomVolume,
                            libre: EspaceDisqueModele.formater(v.libre),
                            total: EspaceDisqueModele.formater(v.total),
                            occupe: EspaceDisqueModele.formater(occupe),
                            fraction: Double(occupe) / Double(v.total),
                            inconnu: false, note: note)
    }

    /// Heure absolue, au format 24 h francais (ruling E10) : un age relatif
    /// (« il y a 42 s ») se figerait entre deux publications du modele, ou
    /// demanderait une horloge, interdite au repos (spec 4.6).
    private static func heure(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        func deux(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        return tr("mesuré à \(deux(c.hour)) h \(deux(c.minute))", "measured at \(deux(c.hour)):\(deux(c.minute))")
    }

    // MARK: - Recuperable

    /// Somme des seules quantites connues exactement (spec 4.1.1). Les entrees
    /// « afficher » et en lecture seule ne libèrent rien : ignorees.
    private static func totalRecuperable(_ lignes: [EspaceDisqueModele.Ligne]) -> TotalRecuperable {
        var somme: Int64 = 0
        var inconnu = false
        for l in lignes {
            let e = l.emplacement
            if e.action == .afficherDansFinder || e.risque == .lectureSeule { continue }
            guard let occupe = l.occupe else { return .enMesure }
            if occupe == .absent { continue }
            if e.action == .supprimerContenu {
                if case .octets(let n) = occupe, !e.partiel { somme += n } else { inconnu = true }
            } else if let r = l.recuperable {
                somme += r
            } else {
                inconnu = true
            }
        }
        guard somme > 0 else { return .aucun }
        let texte = EspaceDisqueModele.formater(somme)
        return inconnu ? .auMoins(texte) : .exact(texte)
    }

    // MARK: - Lignes

    private static func taille(_ m: MesureOccupe?) -> TexteTaille {
        switch m {
        case nil: return .enMesure
        case .octets(let n)?: return .octets(EspaceDisqueModele.formater(n))
        case .absent?: return .absent
        case .accesRefuse?: return .refuse
        case .illisible?: return .illisible
        }
    }

    private static func texteRecuperable(_ l: EspaceDisqueModele.Ligne) -> String? {
        guard let r = l.recuperable, case .octets? = l.occupe else { return nil }
        return tr("récupérable : \(EspaceDisqueModele.formater(r))", "reclaimable: \(EspaceDisqueModele.formater(r))")
    }

    private static func colonneRecuperable(_ l: EspaceDisqueModele.Ligne) -> String? {
        let e = l.emplacement
        guard case .octets(let n)? = l.occupe,
              e.action != .afficherDansFinder, e.risque != .lectureSeule else { return nil }
        if e.action == .supprimerContenu { return e.partiel ? nil : EspaceDisqueModele.formater(n) }
        return l.recuperable.map(EspaceDisqueModele.formater)
    }

    private static func risque(_ r: Risque) -> RisqueAffiche {
        switch r {
        case .sur: return .sur
        case .aVerifier: return .aVerifier
        case .lectureSeule: return .lectureSeule
        }
    }

    /// Meme ordre de priorite que la vue d'origine.
    private static func action(_ l: EspaceDisqueModele.Ligne,
                               peutNettoyer: (Emplacement.ID) -> Bool) -> ActionLigne {
        if l.emplacement.action == .afficherDansFinder { return .afficher }
        if l.occupe == .accesRefuse { return .reglages }
        if l.occupe == .absent { return .aucune }
        if l.actionEnCours { return .enCours }
        return .nettoyer(actif: peutNettoyer(l.id))
    }

    private static func confirmation(_ l: EspaceDisqueModele.Ligne) -> String {
        var texte = l.emplacement.explication
        if l.emplacement.action == .supprimerContenu {
            // Recuperable = occupe pour ces entrees (spec 8.1) ; pas de mesure, pas de montant.
            if case .octets(let n) = l.occupe { texte += tr(" Espace libéré : \(EspaceDisqueModele.formater(n)).", " Space freed: \(EspaceDisqueModele.formater(n)).") }
        } else if let r = l.recuperable {
            let montant = EspaceDisqueModele.formater(r)
            texte += l.emplacement.partiel
                ? tr(" Récupérable : une partie de \(montant).", " Reclaimable: part of \(montant).")
                : tr(" Récupérable : \(montant).", " Reclaimable: \(montant).")
        } else if l.emplacement.partiel {
            texte += tr(" Une partie seulement sera récupérée.", " Only part of it will be reclaimed.")
        }
        return texte
    }
}
