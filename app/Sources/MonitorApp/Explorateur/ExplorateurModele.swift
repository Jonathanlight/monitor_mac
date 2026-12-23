import Foundation
import MonitorCore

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
    /// `node_modules` de projet releves par le parcours en cours ou le dernier ;
    /// tries par taille decroissante, vides a chaque `analyser`.
    @Published public private(set) var nodeModules: [DossierNodeModules] = []
    /// Dernier message de la vue `node_modules`.
    @Published public private(set) var messageNodeModules: String?

    /// Bilan d'une mise a la Corbeille groupee.
    public struct BilanCorbeille: Equatable, Sendable {
        public let deplaces: Int
        public let echecs: Int
        public init(deplaces: Int, echecs: Int) { self.deplaces = deplaces; self.echecs = echecs }
    }

    private let parcoureur: Parcoureur
    private let corbeille: any Corbeille
    private let politique: PolitiqueExplorateur
    private let reconnaisseur: ReconnaisseurExplorateur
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
        self.reconnaisseur = ReconnaisseurExplorateur(racine: parcoureur.racine)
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
        nodeModules = []
        messageNodeModules = nil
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
        case .nodeModules(let releve):
            // Un meme id remplace l'entree (jamais de doublon) ; tri stable et deterministe.
            nodeModules.removeAll { $0.id == releve.id }
            nodeModules.append(releve)
            nodeModules.sort { $0.taille != $1.taille ? $0.taille > $1.taille : $0.id < $1.id }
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
        guard estSousRacineSansLien(noeud.url) else { return }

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
                // Les node_modules releves sous l'element jete partent avec lui.
                nodeModules.removeAll { $0.id == id || $0.id.hasPrefix(id + "/") }
                // Un element jete a l'interieur d'un node_modules en reduit la taille.
                if let i = nodeModules.firstIndex(where: { id.hasPrefix($0.id + "/") }) {
                    let e = nodeModules[i]
                    nodeModules[i] = DossierNodeModules(id: e.id, url: e.url,
                                                        taille: max(0, e.taille - noeud.taille),
                                                        complet: e.complet)
                    nodeModules.sort { $0.taille != $1.taille ? $0.taille > $1.taille : $0.id < $1.id }
                }
                tronquerChemin()
            }
            if let parentId {
                messages[parentId] = tr("« \(noeud.nom) » déplacé dans la Corbeille — "
                    + "l'espace sera libéré quand vous la viderez.",
                    "“\(noeud.nom)” moved to the Trash — the space will be freed when you empty it.")
            }
            messages[id] = nil
        case .failure(let erreur):
            messages[id] = tr("Impossible de mettre à la Corbeille : \(erreur.localizedDescription)",
                              "Couldn’t move to the Trash: \(erreur.localizedDescription)")
        }
    }

    /// Controle au moment de l'action : l'url, resolue, est strictement sous la racine
    /// normalisee, et aucun composant entre la racine et l'url (comprise) n'est un lien.
    /// Le parcours ne suit jamais un lien : un lien apparu depuis est un refus.
    private func estSousRacineSansLien(_ url: URL) -> Bool {
        let base = CheminsEspaceDisque.normalise(parcoureur.racine)
        let prefixe = base.hasSuffix("/") ? base : base + "/"
        guard CheminsEspaceDisque.normalise(url).hasPrefix(prefixe) else { return false }
        let racineLexicale = parcoureur.racine.standardizedFileURL.path
        var courant = url.standardizedFileURL
        while courant.path != racineLexicale {
            guard courant.path.count > racineLexicale.count,
                  !CheminsEspaceDisque.estLienSymbolique(courant) else { return false }
            courant = courant.deletingLastPathComponent().standardizedFileURL
        }
        return true
    }

    // MARK: - Reconnaissance et node_modules

    /// Etiquette et explication d'un dossier reconnu ; nil si aucune regle.
    public func reconnaissance(pour noeud: Noeud) -> Reconnaissance? {
        reconnaisseur.reconnaitre(noeud)
    }

    /// Somme des `node_modules` complets : ceux que « Tout mettre a la Corbeille » enverrait.
    public var totalNodeModulesJetables: Int64 {
        nodeModules.filter(\.complet).reduce(0) { $0 + $1.taille }
    }

    /// Met un `node_modules` releve a la Corbeille. Sans la politique de B (spec 6) :
    /// seuls l'appartenance a la racine et l'absence de lien sont reverifiees.
    @discardableResult
    public func jeterNodeModules(_ id: String) async -> Bool {
        let gen = generation
        let ok = await envoyerNodeModules(id)
        // Une nouvelle analyse lancee entre-temps : pas de message perime.
        guard gen == generation else { return (try? ok?.get()) != nil }
        switch ok {
        case .success:
            messageNodeModules = tr("node_modules déplacé dans la Corbeille — "
                + "l'espace sera libéré quand vous la viderez.",
                "node_modules moved to the Trash — the space will be freed when you empty it.")
        case .failure(let erreur):
            messageNodeModules = tr("Impossible de mettre à la Corbeille : \(erreur.localizedDescription)",
                                    "Couldn’t move to the Trash: \(erreur.localizedDescription)")
        case nil:
            break
        }
        return (try? ok?.get()) != nil
    }

    /// Met a la Corbeille, un par un, les `node_modules` complets ; un echec n'arrete pas les suivants.
    /// Une nouvelle analyse lancee pendant l'envoi l'arrete : ses entrees n'ont pas ete confirmees,
    /// et aucun message n'est donne.
    @discardableResult
    public func jeterTousNodeModules() async -> BilanCorbeille {
        guard !parcoursEnCours else { return BilanCorbeille(deplaces: 0, echecs: 0) }
        let gen = generation
        let cibles = nodeModules.filter(\.complet).map(\.id)
        var deplaces = 0
        var echecs = 0
        for id in cibles {
            guard gen == generation else { break }
            // Toujours relevee et complete au moment de l'envoi (spec 8.4).
            guard nodeModules.contains(where: { $0.id == id && $0.complet }) else { echecs += 1; continue }
            if case .success? = await envoyerNodeModules(id) { deplaces += 1 } else { echecs += 1 }
        }
        let bilan = BilanCorbeille(deplaces: deplaces, echecs: echecs)
        if gen == generation, deplaces + echecs > 0 {
            messageNodeModules = Self.message(bilan)
        }
        return bilan
    }

    /// « 1 dossier déplacé… », « n dossiers déplacés… », « , 1 échec » / « , m échecs » (omis a 0) ;
    /// rien de deplace : « Aucun dossier déplacé, m échec(s). », sans la phrase sur la Corbeille.
    static func message(_ bilan: BilanCorbeille) -> String {
        let echecsEn = bilan.echecs == 1 ? "1 failure" : "\(bilan.echecs) failures"
        let echecs = bilan.echecs == 1 ? "1 échec" : "\(bilan.echecs) échecs"
        guard bilan.deplaces > 0 else {
            return tr("Aucun dossier déplacé, \(echecs).", "No folders moved, \(echecsEn).")
        }
        let deplacesEn = bilan.deplaces == 1 ? "1 folder moved" : "\(bilan.deplaces) folders moved"
        let deplaces = bilan.deplaces == 1 ? "1 dossier déplacé" : "\(bilan.deplaces) dossiers déplacés"
        return tr(deplaces + " dans la Corbeille" + (bilan.echecs > 0 ? ", " + echecs : "")
            + " — l'espace sera libéré quand vous la viderez.",
                  deplacesEn + " to the Trash" + (bilan.echecs > 0 ? ", " + echecsEn : "")
            + " — the space will be freed when you empty it.")
    }

    /// nil : refuse avant tout envoi (parcours en cours, inconnu, deja en cours, hors racine, lien).
    private func envoyerNodeModules(_ id: String) async -> Result<Void, Error>? {
        guard !parcoursEnCours, !enCorbeille.contains(id),
              let entree = nodeModules.first(where: { $0.id == id }),
              estSousRacineSansLien(entree.url) else { return nil }

        enCorbeille.insert(id)
        defer { enCorbeille.remove(id) }
        let gen = generation
        let corbeille = self.corbeille
        let url = entree.url
        let resultat = await Task.detached { Result { try corbeille.jeter(url) } }.value
        guard case .success = resultat else { return resultat }

        // Un nouveau parcours lance entre-temps reflete deja le disque.
        if gen == generation {
            // Hors de l'arbre, il n'y figure que fondu : l'ancetre conserve doit avoir des
            // « Autres elements » ; sinon il n'est plus represente (rien a soustraire deux fois).
            if racine?.retirer(id: id) == nil, let arbre = racine,
               let ancetre = arbre.ancetreConserve(de: id),
               let (noeudAncetre, _) = Self.trouver(ancetre, dans: arbre, parent: nil),
               noeudAncetre.enfants.contains(where: { $0.id == ancetre + "#autres" }) {
                let parent = (id as NSString).deletingLastPathComponent
                racine?.soustraireFondu(ancetreId: ancetre, octets: entree.taille,
                                        fonduDirect: parent == ancetre)
            }
            nodeModules.removeAll { $0.id == id }
            messages[id] = nil
            tronquerChemin()
        }
        return resultat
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
