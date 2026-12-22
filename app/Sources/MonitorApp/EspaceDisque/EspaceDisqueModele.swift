import Foundation

/// Modele de l'onglet Espace disque. Tout ce qui touche au disque ou lance un
/// outil passe hors du fil principal ; seules les publications reviennent ici.
///
/// Regles tenues : une mesure manquante n'est jamais affichee 0 (`occupe` reste
/// nil ou un cas d'echec), un montant libere n'est annonce que s'il a ete
/// mesure (ou imprime par Docker), et une meme entree n'a jamais deux actions
/// en parallele.
@MainActor
public final class EspaceDisqueModele: ObservableObject {

    public struct Ligne: Identifiable, Equatable {
        public let emplacement: Emplacement
        /// nil = mesure en cours.
        public var occupe: MesureOccupe?
        public var recuperable: Int64?
        public var actionEnCours: Bool
        public var message: String?

        public var id: Emplacement.ID { emplacement.id }

        /// 0 si non mesure ou mesure en echec : pour le tri seulement, jamais
        /// pour un affichage.
        public var occupeEnOctets: Int64 {
            if case .octets(let n) = occupe { return n }
            return 0
        }
    }

    /// Triees par occupe decroissant, les lignes non mesurees en fin.
    @Published public private(set) var lignes: [Ligne] = []
    @Published public private(set) var volume: EspaceVolume?
    @Published public private(set) var noteVolume: String?

    static let texteNoteVolume = "L'espace libre du disque a moins augmenté que l'espace libéré : "
        + "macOS peut le retenir un moment (instantanés locaux, espace purgeable)."

    private let nettoyeur: NettoyeurEspace
    private let catalogue: [Emplacement]
    /// Ordre du catalogue, pour departager les egalites au tri.
    private let rang: [Emplacement.ID: Int]
    /// Source de verite du verrou par entree ; `Ligne.actionEnCours` en est le reflet.
    private var actionsEnCours: Set<Emplacement.ID> = []
    private var tacheMesure: Task<Void, Never>?
    /// Incremente a chaque mesure : une publication d'une mesure perimee est ignoree.
    private var generation = 0

    public init(nettoyeur: NettoyeurEspace = NettoyeurEspace(), catalogue: [Emplacement]) {
        self.nettoyeur = nettoyeur
        self.catalogue = catalogue
        var rang: [Emplacement.ID: Int] = [:]
        for (i, e) in catalogue.enumerated() where rang[e.id] == nil { rang[e.id] = i }
        self.rang = rang
    }

    // MARK: - Mesure

    /// Mesure tout le catalogue ; annule la mesure precedente. Rend quand
    /// cette mesure est finie (ou annulee par une suivante).
    public func mesurerTout() async {
        tacheMesure?.cancel()
        generation += 1
        let gen = generation
        let nettoyeur = self.nettoyeur
        let catalogue = self.catalogue
        let tache = Task { @MainActor [weak self] in
            let proposables = await Task.detached {
                catalogue.filter { nettoyeur.estProposable($0) }
            }.value
            guard let self, self.estCourante(gen) else { return }
            self.lignes = proposables.map { e in
                Ligne(emplacement: e, occupe: nil, recuperable: nil,
                      actionEnCours: self.actionsEnCours.contains(e.id),
                      message: self.lignes.first { $0.id == e.id }?.message)
            }
            self.trier()
            // Enfants du groupe : hors du fil principal, annules avec la tache.
            await withTaskGroup(of: Void.self) { groupe in
                groupe.addTask {
                    let v = nettoyeur.espaceVolume()
                    await self.publierVolume(v, gen: gen)
                }
                for e in proposables {
                    groupe.addTask {
                        if Task.isCancelled { return }
                        let occupe = nettoyeur.occupe(e)
                        await self.publierOccupe(occupe, pour: e.id, gen: gen)
                        if occupe == .absent || Task.isCancelled { return }
                        let recuperable = nettoyeur.recuperable(e)
                        await self.publierRecuperable(recuperable, pour: e.id, gen: gen)
                    }
                }
            }
        }
        tacheMesure = tache
        await tache.value
    }

    private func estCourante(_ gen: Int) -> Bool {
        gen == generation && !(tacheMesure?.isCancelled ?? false)
    }

    private func publierVolume(_ v: EspaceVolume?, gen: Int) {
        guard estCourante(gen) else { return }
        volume = v
    }

    private func publierOccupe(_ occupe: MesureOccupe, pour id: Emplacement.ID, gen: Int) {
        guard estCourante(gen) else { return }
        if occupe == .absent, !actionsEnCours.contains(id) {
            lignes.removeAll { $0.id == id }
            return
        }
        modifier(id) { $0.occupe = occupe }
        trier()
    }

    private func publierRecuperable(_ r: Int64?, pour id: Emplacement.ID, gen: Int) {
        guard estCourante(gen) else { return }
        modifier(id) { $0.recuperable = r }
    }

    // MARK: - Action

    /// Mesuree, pas d'action en cours, action autre qu'afficher, occupe > 0.
    public func peutNettoyer(_ id: Emplacement.ID) -> Bool {
        guard let l = lignes.first(where: { $0.id == id }),
              !actionsEnCours.contains(id),
              l.emplacement.action != .afficherDansFinder,
              case .octets(let n) = l.occupe, n > 0 else { return false }
        return true
    }

    public func nettoyer(_ id: Emplacement.ID) async {
        guard peutNettoyer(id), let e = lignes.first(where: { $0.id == id })?.emplacement else { return }
        actionsEnCours.insert(id)
        modifier(id) { $0.actionEnCours = true; $0.message = nil }

        let nettoyeur = self.nettoyeur
        let avant = await Task.detached { nettoyeur.espaceVolume() }.value
        let resultat = await Task.detached { () -> Result<ResultatNettoyage, Error> in
            Result { try nettoyeur.nettoyer(e) }
        }.value

        let message: String
        // Ce qui a ete libere sur le disque, mesure ; Docker n'en fait pas partie
        // (Docker.raw ne retrecit pas), son message le dit deja.
        var libere: Int64 = 0
        switch resultat {
        case .success(.rendu(let n)):
            message = "\(Self.formater(n)) libérés."
            libere = n
        case .success(.renduParDocker(let n)):
            message = "\(Self.formater(n)) rendus à l'intérieur de Docker ; "
                + "le fichier Docker.raw ne rétrécit pas tout de suite."
        case .success(.echec(let texte, let n)):
            message = n > 0 ? "\(texte) — \(Self.formater(n)) ont quand même été libérés." : texte
            libere = n
        case .failure(let erreur):
            // Rien n'est annonce : le montant, s'il y en a un, est inconnu.
            message = "Échec du nettoyage : \(erreur.localizedDescription)"
        }

        // Re-mesure de l'entree, puis relecture du volume.
        let (occupe, recuperable, apres) = await Task.detached {
            let o = nettoyeur.occupe(e)
            let r = o == .absent ? nil : nettoyeur.recuperable(e)
            return (o, r, nettoyeur.espaceVolume())
        }.value

        actionsEnCours.remove(id)
        modifier(id) {
            $0.occupe = occupe
            $0.recuperable = recuperable
            $0.actionEnCours = false
            $0.message = message
        }
        trier()
        if let apres { volume = apres }
        if let avant, let apres, libere > 0, apres.libre - avant.libre < libere / 2 {
            noteVolume = Self.texteNoteVolume
        } else {
            noteVolume = nil
        }
    }

    // MARK: - Outils

    nonisolated static func formater(_ octets: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: octets)
    }

    private func modifier(_ id: Emplacement.ID, _ changement: (inout Ligne) -> Void) {
        guard let i = lignes.firstIndex(where: { $0.id == id }) else { return }
        changement(&lignes[i])
    }

    private func trier() {
        let tries = lignes.sorted { a, b in
            switch (a.occupe == nil, b.occupe == nil) {
            case (false, true): return true
            case (true, false): return false
            default:
                if a.occupeEnOctets != b.occupeEnOctets { return a.occupeEnOctets > b.occupeEnOctets }
                return (rang[a.id] ?? .max) < (rang[b.id] ?? .max)
            }
        }
        if tries.map(\.id) != lignes.map(\.id) { lignes = tries }
    }
}
