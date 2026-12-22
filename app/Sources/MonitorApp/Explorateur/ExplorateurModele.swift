import Foundation

/// Modele de l'onglet Explorateur de disque.
///
/// Le parcours tourne sur une file dediee de priorite `.utility` (jamais sur le
/// pool cooperatif) ; ses evenements reviennent sur l'acteur principal, estampilles
/// d'une generation : tout ce qui vient d'un parcours remplace est ignore.
/// La Corbeille est refusee pendant un parcours, et l'espace n'est jamais annonce
/// comme libere : il ne l'est qu'en vidant la Corbeille.
@MainActor
public final class ExplorateurModele: ObservableObject {
    public enum Phase: Equatable {
        case accueil
        case enCours(termines: Int, total: Int, dossier: String)
        case arrete
        case termine
    }

    @Published public private(set) var phase: Phase = .accueil
    @Published public private(set) var racine: Noeud?
    /// Ids du fil d'Ariane ; [] = racine.
    @Published public private(set) var chemin: [String] = []
    /// Message affiche, par id de noeud.
    @Published public private(set) var messages: [String: String] = [:]

    private let parcoureur: Parcoureur
    private let corbeille: any Corbeille
    private let politique: PolitiqueExplorateur
    private let file: DispatchQueue
    /// Incrementee a chaque `analyser` : une publication d'un parcours perime est ignoree.
    private var generation = 0
    private var jeton: JetonAnnulation?
    /// Ids en cours de mise a la Corbeille : pas deux fois le meme en parallele.
    private var enCorbeille: Set<String> = []

    public convenience init(parcoureur: Parcoureur = Parcoureur(),
                            corbeille: any Corbeille = CorbeilleSysteme(),
                            racinesCatalogue: [URL] = Catalogue.standard(
                                home: URL(fileURLWithPath: NSHomeDirectory())).flatMap(\.racines)) {
        self.init(parcoureur: parcoureur, corbeille: corbeille,
                  racinesCatalogue: racinesCatalogue, file: nil)
    }

    /// `file` : file d'execution du parcours, injectable pour les tests (qui la suspendent).
    init(parcoureur: Parcoureur, corbeille: any Corbeille, racinesCatalogue: [URL], file: DispatchQueue?) {
        self.parcoureur = parcoureur
        self.corbeille = corbeille
        self.politique = PolitiqueExplorateur(racine: parcoureur.racine, racinesCatalogue: racinesCatalogue)
        self.file = file ?? DispatchQueue(label: "explorateur.parcours", qos: .utility)
    }

    public var courant: Noeud? {
        racine?.descendant(chemin: chemin)
    }

    private var parcoursEnCours: Bool {
        if case .enCours = phase { return true }
        return false
    }

    // MARK: - Parcours

    /// Annule le parcours precedent et repart de zero.
    public func analyser() {
        jeton?.annuler()
        generation += 1
        let gen = generation
        let jeton = JetonAnnulation()
        self.jeton = jeton
        racine = nil
        chemin = []
        messages = [:]
        phase = .enCours(termines: 0, total: 0, dossier: "")

        // Le modele (acteur principal, donc Sendable) est retenu le temps du parcours ;
        // `arreter` ou un nouvel `analyser` l'abregent.
        let parcoureur = self.parcoureur
        file.async {
            let resultat = parcoureur.parcourir(jeton: jeton) { evenement in
                Task { @MainActor in self.recevoir(evenement, generation: gen) }
            }
            Task { @MainActor in self.terminer(resultat, generation: gen, jeton: jeton) }
        }
    }

    /// Annule le parcours ; l'arbre partiel rendu par le parcoureur remplacera l'arbre.
    public func arreter() {
        guard parcoursEnCours else { return }
        jeton?.annuler()
    }

    private func recevoir(_ evenement: EvenementParcours, generation gen: Int) {
        guard gen == generation, case let .enCours(termines, total, dossier) = phase else { return }
        switch evenement {
        case .debut(let enfants):
            racine = Noeud.assembler(id: CheminsEspaceDisque.normalise(parcoureur.racine),
                                     url: parcoureur.racine, nom: parcoureur.racine.lastPathComponent,
                                     genre: .dossier, etat: .enCours, enfants: enfants)
            phase = .enCours(termines: 0, total: enfants.count, dossier: dossier)
        case let .enfantTermine(noeud, nouveauxTermines, nouveauTotal):
            // `remplacerEnfant` ajoute un id inconnu : on ne remplace qu'un enfant annonce.
            if racine?.enfants.contains(where: { $0.id == noeud.id }) == true {
                racine?.remplacerEnfant(noeud)
            }
            phase = .enCours(termines: max(termines, nouveauxTermines), total: nouveauTotal, dossier: dossier)
        case .dossierCourant(let courant):
            phase = .enCours(termines: termines, total: total, dossier: courant)
        case .nodeModules:
            break  // rempli par la vue node_modules (tache 4)
        }
        tronquerChemin()
    }

    private func terminer(_ resultat: Noeud, generation gen: Int, jeton: JetonAnnulation) {
        guard gen == generation, parcoursEnCours else { return }
        racine = resultat
        phase = resultat.etat == .incomplet ? .arrete : .termine
        self.jeton = nil
        tronquerChemin()
    }

    // MARK: - Navigation

    /// Descend dans un enfant direct du noeud courant, s'il est navigable.
    public func ouvrir(_ id: String) {
        guard let enfant = courant?.enfants.first(where: { $0.id == id }), enfant.estNavigable else { return }
        chemin.append(id)
    }

    /// Remonte au niveau `index` du fil d'Ariane ; -1 = racine.
    public func remonter(a index: Int) {
        guard index >= -1, index < chemin.count else { return }
        chemin = Array(chemin.prefix(index + 1))
    }

    /// Garde le plus long prefixe du chemin qui se resout en dossiers navigables.
    private func tronquerChemin() {
        guard var noeud = racine else {
            if !chemin.isEmpty { chemin = [] }
            return
        }
        var valide: [String] = []
        for id in chemin {
            guard let enfant = noeud.enfants.first(where: { $0.id == id }), enfant.estNavigable else { break }
            valide.append(id)
            noeud = enfant
        }
        if valide != chemin { chemin = valide }
    }

    // MARK: - Actions

    /// Ce que l'interface peut proposer pour ce noeud ; pas de Corbeille pendant un parcours.
    public func action(pour noeud: Noeud) -> ActionPermise {
        let permise = politique.action(pour: noeud)
        if permise == .corbeille, parcoursEnCours { return .afficherSeulement(.parcoursEnCours) }
        return permise
    }

    /// Met l'element `id` a la Corbeille, apres avoir reverifie la politique et
    /// l'appartenance a la racine au moment de l'action.
    public func jeter(_ id: String) async {
        guard let racine, !enCorbeille.contains(id),
              let (noeud, parentId) = Self.trouver(id, dans: racine, parent: nil),
              action(pour: noeud) == .corbeille else { return }
        let base = CheminsEspaceDisque.normalise(parcoureur.racine)
        let prefixe = base.hasSuffix("/") ? base : base + "/"
        guard CheminsEspaceDisque.normalise(noeud.url).hasPrefix(prefixe) else { return }

        enCorbeille.insert(id)
        defer { enCorbeille.remove(id) }
        let gen = generation
        let corbeille = self.corbeille
        let url = noeud.url
        let resultat = await Task.detached { Result { try corbeille.jeter(url) } }.value

        switch resultat {
        case .success:
            // Un nouveau parcours lance entre-temps reflete deja le disque.
            if gen == generation {
                self.racine?.retirer(id: id)
                tronquerChemin()
            }
            if let parentId {
                messages[parentId] = "« \(noeud.nom) » déplacé dans la Corbeille — "
                    + "l'espace sera libéré quand vous la viderez."
            }
            messages[id] = nil
        case .failure(let erreur):
            messages[id] = "Impossible de mettre à la Corbeille : \(erreur.localizedDescription)"
        }
    }

    /// Cherche `id` dans l'arbre ; rend le noeud et l'id de son parent.
    private static func trouver(_ id: String, dans noeud: Noeud, parent: String?) -> (Noeud, String?)? {
        if noeud.id == id { return (noeud, parent) }
        // Les ids sont des chemins : on ne descend que dans la branche qui peut le contenir.
        for enfant in noeud.enfants where enfant.id == id || id.hasPrefix(enfant.id + "/") {
            if let trouve = trouver(id, dans: enfant, parent: noeud.id) { return trouve }
        }
        return nil
    }
}
