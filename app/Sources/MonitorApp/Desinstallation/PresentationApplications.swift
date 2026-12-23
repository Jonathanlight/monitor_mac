import Foundation
import MonitorCore

/// Ce que les trois themes affichent de l'onglet Applications, deja mis en
/// forme : textes, etats et regles ecrits une fois ici, mot pour mot comme la
/// vue d'origine. Copie ses valeurs hors du modele (aucune reference gardee) ;
/// ne touche pas au disque. L'icone n'y est pas : la vue la charge depuis `url`.
public struct PresentationApplications: Equatable, Sendable {

    public struct LigneApplication: Equatable, Sendable, Identifiable {
        public let id: String
        public let url: URL
        public let nom: String
        /// Version, ou « identifiant illisible » ; nil sans version.
        public let sousTitre: String?
        /// Dossier de l'app, seulement si une autre copie du meme identifiant est listee.
        public let dossierParent: String?
        /// Sans identifiant : jamais desinstallable.
        public let attenue: Bool
        public let taille: String
        /// Mesure pas encore publiee : la vue montre un indicateur, pas un chiffre.
        public let tailleEnCours: Bool
        /// Acces refuse ou illisible : texte en orange.
        public let tailleAlerte: Bool
    }

    public struct LigneTrace: Equatable, Sendable, Identifiable {
        public let id: String
        /// « ~/Library/Caches/x » (compte) ou « /Library/x » (systeme).
        public let chemin: String
        public let cheminComplet: String
        public let coche: Bool
        public let service: Bool
        public let lien: Bool
        /// « À vérifier : raison » ; nil pour une trace sure.
        public let aVerifier: String?
        public let taille: String
        public let tailleEnCours: Bool
        public let tailleAlerte: Bool
    }

    public struct LigneIllisible: Equatable, Sendable {
        public let chemin: String
        public let raison: String
    }

    public struct DetailApplication: Equatable, Sendable {
        public let id: String
        public let url: URL
        public let nom: String
        /// « version — identifiant » (ou « identifiant illisible »).
        public let ligneIdentite: String
        public let chemin: String
        public let taille: String
        public let tailleEnCours: Bool
        public let tailleAlerte: Bool
        public let rechercheEnCours: Bool
        public let avertissementAutreCopie: String?
        /// Recherche finie sans aucune trace.
        public let sansTrace: String?
        public let compte: [LigneTrace]
        public let systeme: [LigneTrace]
        public let titreIllisibles: String
        public let noteIllisibles: String
        public let illisibles: [LigneIllisible]
        public let boutonAccesComplet: Bool
        /// « N élément(s), [au moins ]X » ; « identifiant illisible » sans
        /// identifiant ; nil tant que la recherche n'est pas publiee.
        public let recapitulatif: String?
        public let peutDesinstaller: Bool
        public let titreConfirmation: String
        public let messageConfirmation: String
    }

    public struct BilanPresente: Equatable, Sendable {
        public let titre: String
        public let messages: [String]
        /// Arret refuse : le premier message s'ecrit en orange.
        public let refus: Bool
        /// « Échec » ou « Échecs » ; vide sans echec.
        public let titreEchecs: String
        public let echecs: [ElementBilan]
    }

    public let lignes: [LigneApplication]
    public let selection: String?
    /// Lecture de l'inventaire en cours sur une liste vide.
    public let chargement: Bool
    public let detail: DetailApplication?
    public let enCours: Bool
    /// Le bilan s'affiche dans le pied du detail de son app, ou seul quand
    /// l'app a quitte la liste ; nil pour une autre app ou pendant l'action.
    public let bilan: BilanPresente?

    @MainActor
    public init(modele: DesinstallationModele, filtre: String) {
        lignes = modele.applicationsAffichees(filtre: filtre).map { app in
            let t = Self.taille(modele.tailles[app.id])
            let sousTitre = app.identifiant == nil ? tr("identifiant illisible", "unreadable identifier") : app.version
            return LigneApplication(
                id: app.id, url: app.url, nom: app.nom, sousTitre: sousTitre,
                dossierParent: modele.aPlusieursCopies(app)
                    ? app.url.deletingLastPathComponent().path : nil,
                attenue: app.identifiant == nil,
                taille: t.texte, tailleEnCours: t.enCours, tailleAlerte: t.alerte)
        }
        selection = modele.selection
        chargement = modele.chargementEnCours && modele.applications.isEmpty
        enCours = modele.enCours

        let appDetail = modele.selection.flatMap { id in modele.applications.first { $0.id == id } }
        detail = appDetail.map { Self.detail($0, modele: modele) }

        if !modele.enCours, let issue = modele.issue, let appIssue = modele.appDeIssue,
           appDetail == nil || appDetail?.id == appIssue.id {
            bilan = Self.bilan(issue, nom: appIssue.nom)
        } else {
            bilan = nil
        }
    }

    // MARK: - Textes

    /// « N élément(s), [au moins ]X ».
    public static func recapitulatif(nombre: Int, taille: String, complete: Bool) -> String {
        tr("\(nombre) \(nombre > 1 ? "éléments" : "élément"), " + (complete ? "" : "au moins ") + taille,
           "\(nombre) \(nombre > 1 ? "items" : "item"), " + (complete ? "" : "at least ") + taille)
    }

    private struct TailleAffichee {
        let texte: String
        let enCours: Bool
        let alerte: Bool
    }

    /// Jamais 0 pour une mesure manquante.
    private static func taille(_ mesure: MesureOccupe?) -> TailleAffichee {
        switch mesure {
        case nil: return TailleAffichee(texte: "", enCours: true, alerte: false)
        case .octets(let n)?: return TailleAffichee(texte: AffichageTaille.texte(octets: n), enCours: false, alerte: false)
        case .absent?: return TailleAffichee(texte: tr("absent", "missing"), enCours: false, alerte: false)
        case .accesRefuse?: return TailleAffichee(texte: tr("accès refusé", "access denied"), enCours: false, alerte: true)
        case .illisible?: return TailleAffichee(texte: tr("taille inconnue", "unknown size"), enCours: false, alerte: true)
        }
    }

    // MARK: - Detail

    @MainActor
    private static func detail(_ app: ApplicationInstallee, modele: DesinstallationModele) -> DetailApplication {
        let recherche = modele.recherche
        let traces = recherche?.traces ?? []
        let enCoursRecherche = modele.rechercheEnCours
        let t = taille(modele.tailles[app.id])
        let illisibles = recherche?.illisibles ?? []
        let nombre = modele.tracesCochees.count + 1
        let tailleCochee = AffichageTaille.texte(octets: modele.tailleCochee)

        let recap: String?
        if app.identifiant == nil {
            recap = tr("identifiant illisible", "unreadable identifier")
        } else if recherche != nil {
            recap = recapitulatif(nombre: nombre, taille: tailleCochee, complete: modele.tailleCocheeComplete)
        } else {
            recap = nil
        }

        return DetailApplication(
            id: app.id, url: app.url, nom: app.nom,
            ligneIdentite: [app.version, app.identifiant ?? tr("identifiant illisible", "unreadable identifier")]
                .compactMap { $0 }.joined(separator: " — "),
            chemin: app.url.path,
            taille: t.texte, tailleEnCours: t.enCours, tailleAlerte: t.alerte,
            rechercheEnCours: enCoursRecherche,
            avertissementAutreCopie: !enCoursRecherche && recherche?.autreCopieInstallee == true
                ? tr("Une autre copie de cette app reste installée ; ses réglages sont partagés. "
                     + "Aucune trace n'est cochée.",
                     "Another copy of this app stays installed; its settings are shared. "
                     + "No leftovers are checked.")
                : nil,
            sansTrace: !enCoursRecherche && recherche != nil && traces.isEmpty
                ? tr("Aucune trace trouvée : seule l'application ira à la Corbeille.",
                     "No leftovers found: only the app will go to the Trash.") : nil,
            compte: enCoursRecherche ? [] : traces.filter { $0.portee == .compte }.map { ligne($0, modele: modele) },
            systeme: enCoursRecherche ? [] : traces.filter { $0.portee == .systeme }.map { ligne($0, modele: modele) },
            titreIllisibles: illisibles.count > 1 ? tr("Emplacements illisibles", "Unreadable locations") : tr("Emplacement illisible", "Unreadable location"),
            noteIllisibles: tr("Des traces peuvent s'y trouver sans être listées.", "Leftovers may be there without being listed."),
            illisibles: enCoursRecherche ? [] : illisibles.map {
                LigneIllisible(chemin: $0.chemin, raison: $0.accesRefuse ? tr("accès refusé par macOS", "access denied by macOS") : tr("lien non suivi", "link not followed"))
            },
            boutonAccesComplet: !enCoursRecherche && illisibles.contains(where: \.accesRefuse),
            recapitulatif: enCoursRecherche ? nil : recap,
            peutDesinstaller: modele.pretPourDesinstaller,
            titreConfirmation: DesinstallationModele.titreConfirmation(nom: app.nom),
            messageConfirmation: DesinstallationModele.texteConfirmation(
                nombre: nombre, taille: tailleCochee, complete: modele.tailleCocheeComplete,
                cheminsSysteme: modele.cheminsSystemeCoches))
    }

    @MainActor
    private static func ligne(_ trace: Trace, modele: DesinstallationModele) -> LigneTrace {
        let t = taille(modele.taillesTraces[trace.id])
        let prefixe = trace.portee == .compte ? "~/" : "/"
        let verifier: String?
        if case .aVerifier(let raison) = trace.confiance { verifier = tr("À vérifier : \(raison)", "Check first: \(raison)") } else { verifier = nil }
        return LigneTrace(
            id: trace.id,
            chemin: prefixe + trace.emplacement + "/" + trace.url.lastPathComponent,
            cheminComplet: trace.url.path,
            coche: modele.cochees.contains(trace.id),
            service: trace.estService, lien: trace.estLien, aVerifier: verifier,
            taille: t.texte, tailleEnCours: t.enCours, tailleAlerte: t.alerte)
    }

    // MARK: - Bilan

    @MainActor
    private static func bilan(_ issue: IssueDesinstallation, nom: String) -> BilanPresente {
        let titre = DesinstallationModele.titre(issue: issue, nom: nom)
        switch issue {
        case .arretRefuse(let message):
            return BilanPresente(titre: titre, messages: [message, tr("Rien n'a été déplacé.", "Nothing was moved.")],
                                 refus: true, titreEchecs: "", echecs: [])
        case .bilan(let bilan):
            return BilanPresente(
                titre: titre, messages: [bilan.message], refus: false,
                titreEchecs: bilan.echecs.isEmpty ? "" : (bilan.echecs.count > 1 ? tr("Échecs", "Failures") : tr("Échec", "Failure")),
                echecs: bilan.echecs)
        }
    }
}
