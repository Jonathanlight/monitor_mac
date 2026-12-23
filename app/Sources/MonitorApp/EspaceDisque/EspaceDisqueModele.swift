import Foundation
import MonitorCore

/// Issue du dernier nettoyage d'une ligne, pour colorer son message.
public enum StatutNettoyage: Equatable, Sendable {
    case succes, succesPartiel, echec
}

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
        /// nil tant qu'aucun nettoyage n'a laisse de message.
        public var statut: StatutNettoyage?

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
    /// Fin du dernier `mesurerTout()` complet ; nil avant la premiere mesure.
    @Published public private(set) var mesureLe: Date?

    nonisolated static var texteNoteVolume: String {
        tr("L'espace libre du disque a moins augmenté que l'espace libéré : "
            + "macOS peut le retenir un moment (instantanés locaux, espace purgeable).",
           "Free disk space grew by less than the space freed: "
            + "macOS may hold on to it for a while (local snapshots, purgeable space).")
    }

    private let nettoyeur: NettoyeurEspace
    private let catalogue: [Emplacement]
    /// Ordre du catalogue, pour departager les egalites au tri.
    private let rang: [Emplacement.ID: Int]
    /// Source de verite du verrou par entree ; `Ligne.actionEnCours` en est le reflet.
    private var actionsEnCours: Set<Emplacement.ID> = []
    private var tacheMesure: Task<Void, Never>?
    /// Incremente a chaque mesure : une publication d'une mesure perimee est ignoree.
    private var generation = 0
    /// Incremente par `nettoyer` au debut et a la fin de chaque action sur
    /// l'entree : une mesure lancee avant ou pendant l'action ne publie pas
    /// par-dessus la re-mesure de l'action.
    private var versionLigne: [Emplacement.ID: Int] = [:]
    /// Meme principe pour le volume, relu a la fin de chaque action.
    private var versionVolume = 0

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
            // Une ligne dont l'action tourne est gardee telle quelle, meme si
            // l'entree n'est plus proposable : l'issue de l'action s'y affichera.
            let enAction = self.lignes.filter { self.actionsEnCours.contains($0.id) }
            var nouvelles = proposables.filter { !self.actionsEnCours.contains($0.id) }.map { e in
                Ligne(emplacement: e, occupe: nil, recuperable: nil, actionEnCours: false,
                      message: self.lignes.first { $0.id == e.id }?.message,
                      statut: self.lignes.first { $0.id == e.id }?.statut)
            }
            nouvelles.append(contentsOf: enAction)
            self.lignes = nouvelles
            self.trier()
            let aMesurer = proposables.filter { !self.actionsEnCours.contains($0.id) }
                .map { (e: $0, version: self.versionLigne[$0.id, default: 0]) }
            let versionVolume = self.versionVolume
            // Enfants du groupe : hors du fil principal, annules avec la tache.
            await withTaskGroup(of: Void.self) { groupe in
                groupe.addTask {
                    let v = nettoyeur.espaceVolume()
                    await self.publierVolume(v, gen: gen, version: versionVolume)
                }
                for (e, version) in aMesurer {
                    groupe.addTask {
                        if Task.isCancelled { return }
                        let occupe = nettoyeur.occupe(e)
                        await self.publierOccupe(occupe, pour: e.id, gen: gen, version: version)
                        if occupe == .absent || Task.isCancelled { return }
                        let recuperable = nettoyeur.recuperable(e)
                        await self.publierRecuperable(recuperable, pour: e.id, gen: gen, version: version)
                    }
                }
            }
            // Mesure complete : ni annulee ni remplacee par une suivante.
            if self.estCourante(gen) { self.mesureLe = Date() }
        }
        tacheMesure = tache
        await tache.value
    }

    private func estCourante(_ gen: Int) -> Bool {
        gen == generation && !(tacheMesure?.isCancelled ?? false)
    }

    /// Vrai si une mesure de l'entree, lancee a `version`, peut encore publier :
    /// mesure courante, aucune action en cours, aucune action depuis son lancement.
    private func estAJour(_ id: Emplacement.ID, gen: Int, version: Int) -> Bool {
        estCourante(gen) && !actionsEnCours.contains(id)
            && versionLigne[id, default: 0] == version
    }

    private func publierVolume(_ v: EspaceVolume?, gen: Int, version: Int) {
        guard estCourante(gen), version == versionVolume else { return }
        volume = v
    }

    private func publierOccupe(_ occupe: MesureOccupe, pour id: Emplacement.ID, gen: Int, version: Int) {
        guard estAJour(id, gen: gen, version: version) else { return }
        if occupe == .absent {
            lignes.removeAll { $0.id == id }
            return
        }
        modifier(id) { $0.occupe = occupe }
        trier()
    }

    private func publierRecuperable(_ r: Int64?, pour id: Emplacement.ID, gen: Int, version: Int) {
        guard estAJour(id, gen: gen, version: version) else { return }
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
        versionLigne[id, default: 0] += 1
        modifier(id) { $0.actionEnCours = true; $0.message = nil; $0.statut = nil }

        let nettoyeur = self.nettoyeur
        let avant = await Task.detached { nettoyeur.espaceVolume() }.value
        let resultat = await Task.detached { () -> Result<ResultatNettoyage, Error> in
            Result { try nettoyeur.nettoyer(e) }
        }.value

        let message: String
        let statut: StatutNettoyage
        switch resultat {
        case .success(.rendu(let n)):
            message = tr("\(Self.formater(n)) libérés.", "\(Self.formater(n)) freed.")
            statut = .succes
        case .success(.renduParDocker(let n?)):
            message = tr("\(Self.formater(n)) rendus à l'intérieur de Docker ; "
                + "le fichier Docker.raw ne rétrécit pas tout de suite.",
                         "\(Self.formater(n)) given back inside Docker; "
                + "the Docker.raw file does not shrink right away.")
            statut = .succes
        case .success(.renduParDocker(nil)):
            message = tr("Docker a terminé ; espace rendu non communiqué.", "Docker finished; the space given back was not reported.")
            statut = .succes
        case .success(.echec(let texte, let n)):
            message = n > 0 ? tr("\(texte) — \(Self.formater(n)) ont quand même été libérés.", "\(texte) — \(Self.formater(n)) were still freed.") : texte
            statut = n > 0 ? .succesPartiel : .echec
        case .failure(let erreur):
            // Rien n'est annonce : le montant, s'il y en a un, est inconnu.
            message = tr("Échec du nettoyage : \(erreur.localizedDescription)", "Cleaning failed: \(erreur.localizedDescription)")
            statut = .echec
        }

        // Re-mesure de l'entree, puis relecture du volume.
        let (occupe, recuperable, apres) = await Task.detached {
            let o = nettoyeur.occupe(e)
            let r = o == .absent ? nil : nettoyeur.recuperable(e)
            return (o, r, nettoyeur.espaceVolume())
        }.value

        actionsEnCours.remove(id)
        versionLigne[id, default: 0] += 1
        versionVolume += 1
        modifier(id) {
            $0.occupe = occupe
            $0.recuperable = recuperable
            $0.actionEnCours = false
            $0.message = message
            $0.statut = statut
        }
        trier()
        if let apres { volume = apres }
        noteVolume = Self.noteVolumeApres(avant: avant, apres: apres, resultat: try? resultat.get())
    }

    // MARK: - Outils

    /// Note quand l'espace libre du volume a augmente de moins de la moitie de
    /// ce qui a ete libere sur le disque. Docker n'en libere pas (Docker.raw ne
    /// retrecit pas, son message le dit deja) ; un echec leve non plus (montant
    /// inconnu, `resultat` nil).
    nonisolated static func noteVolumeApres(avant: EspaceVolume?, apres: EspaceVolume?,
                                            resultat: ResultatNettoyage?) -> String? {
        let libere: Int64
        switch resultat {
        case .rendu(let n)?: libere = n
        case .echec(_, let n)?: libere = n
        case .renduParDocker?, nil: libere = 0
        }
        guard let avant, let apres, libere > 0,
              apres.libre - avant.libre < libere / 2 else { return nil }
        return texteNoteVolume
    }

    nonisolated static func formater(_ octets: Int64) -> String {
        texteOctets(octets)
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
