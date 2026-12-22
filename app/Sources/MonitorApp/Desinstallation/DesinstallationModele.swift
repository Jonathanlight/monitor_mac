import Foundation

/// Modele de l'onglet Applications (spec 4, 6, 7). Tout ce qui touche au
/// disque (inventaire, tailles, recherche, desinstallation) passe hors du fil
/// principal ; seules les publications reviennent ici.
///
/// Regles tenues : une seule desinstallation a la fois ; elle ne part que sur
/// la recherche de l'app selectionnee, publiee depuis le dernier `choisir` ;
/// une app n'est retiree de la liste que si elle a effectivement disparu du
/// disque ; une app sans identifiant n'est jamais desinstallee.
@MainActor
public final class DesinstallationModele: ObservableObject {

    @Published public private(set) var applications: [ApplicationInstallee] = []
    /// Par id d'app. Absent = mesure en cours.
    @Published public private(set) var tailles: [String: MesureOccupe] = [:]
    @Published public private(set) var selection: ApplicationInstallee.ID?
    @Published public private(set) var recherche: ResultatRecherche?
    /// Par id de trace de la recherche courante. Absent = mesure en cours.
    @Published public private(set) var taillesTraces: [Trace.ID: MesureOccupe] = [:]
    @Published public var cochees: Set<Trace.ID> = []
    @Published public private(set) var chargementEnCours = false
    @Published public private(set) var rechercheEnCours = false
    @Published public private(set) var enCours = false
    @Published public private(set) var issue: IssueDesinstallation?
    /// L'app sur laquelle porte `issue` (elle peut avoir quitte la liste).
    @Published public private(set) var appDeIssue: ApplicationInstallee?

    private let inventaire: InventaireApplications
    private let rechercheTraces: RechercheTraces
    private let desinstalleur: Desinstalleur
    private let mesureur = MesureurOccupe()

    /// Incremente a chaque `charger` : une mesure perimee ne publie pas.
    private var generationChargement = 0
    /// Incremente a chaque `choisir` : une recherche perimee ne publie pas,
    /// et `desinstaller` refuse une recherche d'une autre generation.
    private var generationSelection = 0
    /// Generation et app de la recherche publiee.
    private var rechercheGeneration: Int?
    private var rechercheApp: ApplicationInstallee.ID?

    public init(inventaire: InventaireApplications = .init(),
                rechercheTraces: RechercheTraces = .init(
                    racineCompte: FileManager.default.homeDirectoryForCurrentUser),
                desinstalleur: Desinstalleur? = nil) {
        self.inventaire = inventaire
        self.rechercheTraces = rechercheTraces
        self.desinstalleur = desinstalleur
            ?? Desinstalleur(recherche: rechercheTraces, arret: ArretApplication())
    }

    // MARK: - Chargement

    /// Inventaire puis tailles une par une, hors du fil principal. Rend quand
    /// toutes les tailles sont publiees (ou qu'un chargement suivant a pris
    /// la main).
    public func charger() async {
        generationChargement += 1
        let gen = generationChargement
        chargementEnCours = true
        let inventaire = self.inventaire
        let apps = await Task.detached { inventaire.lister() }.value
        guard gen == generationChargement else { return }
        // Une app en cours de desinstallation reste listee jusqu'au bilan.
        applications = apps
        tailles = tailles.filter { id, _ in apps.contains { $0.id == id } }
        let mesureur = self.mesureur
        for app in apps {
            let url = app.url
            let taille = await Task.detached { mesureur.mesurer(racines: [url], exclusions: []) }.value
            guard gen == generationChargement else { return }
            if applications.contains(where: { $0.id == app.id }) { tailles[app.id] = taille }
        }
        chargementEnCours = false
    }

    /// Filtree par nom (sans egard a la casse), triee par taille decroissante ;
    /// les apps non mesurees en fin, dans l'ordre de l'inventaire (par nom).
    public func applicationsAffichees(filtre: String) -> [ApplicationInstallee] {
        let texte = filtre.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtrees = texte.isEmpty
            ? applications
            : applications.filter { $0.nom.localizedCaseInsensitiveContains(texte) }
        let rang = Dictionary(filtrees.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return filtrees.sorted { a, b in
            let ta = octets(tailles[a.id]), tb = octets(tailles[b.id])
            if ta != tb { return (ta ?? -1) > (tb ?? -1) }
            return rang[a.id, default: 0] < rang[b.id, default: 0]
        }
    }

    /// Une autre app listee porte le meme identifiant (spec 9.2).
    public func aPlusieursCopies(_ app: ApplicationInstallee) -> Bool {
        guard let identifiant = app.identifiant else { return false }
        return applications.contains { $0.id != app.id && $0.identifiant == identifiant }
    }

    // MARK: - Choix

    /// Recherche des traces hors du fil principal ; coche les traces sures.
    /// Sans effet pendant une desinstallation.
    public func choisir(_ id: ApplicationInstallee.ID) async {
        await choisir(id, garderIssue: false)
    }

    private func choisir(_ id: ApplicationInstallee.ID, garderIssue: Bool) async {
        guard !enCours, let app = applications.first(where: { $0.id == id }) else { return }
        generationSelection += 1
        let gen = generationSelection
        selection = id
        recherche = nil
        rechercheGeneration = nil
        rechercheApp = nil
        taillesTraces = [:]
        cochees = []
        if !garderIssue {
            issue = nil
            appDeIssue = nil
        }
        rechercheEnCours = true
        let rechercheTraces = self.rechercheTraces
        let toutes = applications
        let resultat = await Task.detached { rechercheTraces.rechercher(pour: app, toutes: toutes) }.value
        guard gen == generationSelection, selection == id else { return }
        recherche = resultat
        rechercheGeneration = gen
        rechercheApp = id
        cochees = Set(resultat.traces.filter(\.cocheeParDefaut).map(\.id))
        rechercheEnCours = false
        let mesureur = self.mesureur
        for trace in resultat.traces {
            let taille = await Task.detached { Self.mesurer(trace, avec: mesureur) }.value
            guard gen == generationSelection else { return }
            taillesTraces[trace.id] = taille
        }
    }

    /// Un lien est compte pour lui-meme (jamais suivi) ; un fichier par sa
    /// taille allouee ; un dossier par le mesureur de l'espace disque.
    nonisolated static func mesurer(_ trace: Trace, avec mesureur: MesureurOccupe) -> MesureOccupe {
        if trace.estDossier && !trace.estLien {
            return mesureur.mesurer(racines: [trace.url], exclusions: [])
        }
        do {
            let valeurs = try trace.url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
            return .octets(Int64(valeurs.totalFileAllocatedSize ?? 0))
        } catch {
            if CheminsEspaceDisque.est(error, absente: true) { return .absent }
            return CheminsEspaceDisque.est(error, absente: false) ? .accesRefuse : .illisible
        }
    }

    /// L'app est desinstallable : identifiant lisible.
    public func peutDesinstaller(_ id: ApplicationInstallee.ID) -> Bool {
        applications.first { $0.id == id }?.identifiant != nil
    }

    /// Traces cochees de la recherche courante.
    public var tracesCochees: [Trace] {
        recherche?.traces.filter { cochees.contains($0.id) } ?? []
    }

    /// App + traces cochees mesurees ; une mesure manquante ne compte pas
    /// (voir `tailleCocheeComplete`).
    public var tailleCochee: Int64 {
        var total = selection.flatMap { octets(tailles[$0]) } ?? 0
        for trace in tracesCochees { total += octets(taillesTraces[trace.id]) ?? 0 }
        return total
    }

    /// Vrai si l'app et chaque trace cochee ont une taille mesuree.
    public var tailleCocheeComplete: Bool {
        guard let id = selection, octets(tailles[id]) != nil else { return false }
        return tracesCochees.allSatisfy { octets(taillesTraces[$0.id]) != nil }
    }

    /// La recherche publiee est celle de la selection courante.
    public var pretPourDesinstaller: Bool {
        guard !enCours, let id = selection, peutDesinstaller(id), recherche != nil else { return false }
        return rechercheApp == id && rechercheGeneration == generationSelection
    }

    // MARK: - Desinstallation

    /// Refuse si une desinstallation tourne, si la recherche publiee n'est
    /// pas celle de la selection courante, ou si l'app n'a pas d'identifiant.
    public func desinstaller() async {
        guard pretPourDesinstaller, let id = selection,
              let app = applications.first(where: { $0.id == id })
        else { return }
        let traces = tracesCochees
        enCours = true
        issue = nil
        appDeIssue = app
        let desinstalleur = self.desinstalleur
        let (resultat, existe) = await Task.detached {
            let r = desinstalleur.desinstaller(app, traces: traces)
            return (r, Desinstalleur.existeReel(app.url))
        }.value
        enCours = false
        issue = resultat
        guard case .bilan(let bilan) = resultat else { return }
        if bilan.deplaces > 0 && !existe {
            applications.removeAll { $0.id == id }
            tailles[id] = nil
            if selection == id {
                // Invalide aussi toute recherche ou mesure encore en vol.
                generationSelection += 1
                selection = nil
                recherche = nil
                rechercheGeneration = nil
                rechercheApp = nil
                taillesTraces = [:]
                cochees = []
            }
        } else if selection == id {
            // L'app reste : la recherche est relue, le bilan reste affiche.
            await choisir(id, garderIssue: true)
        }
    }

    /// Efface le bilan affiche ; sans effet pendant une desinstallation.
    public func fermerIssue() {
        guard !enCours else { return }
        issue = nil
        appDeIssue = nil
    }

    // MARK: - Textes

    public static func titreConfirmation(nom: String) -> String {
        "Désinstaller « \(nom) » ?"
    }

    public static func texteConfirmation(nombre: Int, taille: String, complete: Bool) -> String {
        let montant = complete ? taille : "au moins \(taille)"
        let sujet = nombre > 1 ? "\(nombre) éléments (\(montant)) iront" : "\(nombre) élément (\(montant)) ira"
        return "\(sujet) à la Corbeille. Les éléments système demandent votre mot de passe ; "
            + "les services restent actifs jusqu'au redémarrage."
    }

    /// « desinstallee » seulement si le bilan est complet.
    public static func titre(issue: IssueDesinstallation, nom: String) -> String {
        switch issue {
        case .arretRefuse: return "Désinstallation annulée"
        case .bilan(let b): return b.complete ? "« \(nom) » a été désinstallée." : "Désinstallation incomplète"
        }
    }

    private func octets(_ mesure: MesureOccupe?) -> Int64? {
        if case .octets(let n)? = mesure { return n }
        return nil
    }
}
