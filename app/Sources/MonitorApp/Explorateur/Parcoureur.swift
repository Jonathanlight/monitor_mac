import Foundation
import MonitorCore

/// Evenements emis pendant le parcours (sur le fil du parcours).
public enum EvenementParcours: Sendable {
    case debut(enfants: [Noeud])                 // enfants directs de la racine, etat .enCours, taille 0
    case enfantTermine(Noeud, termines: Int, total: Int)
    case dossierCourant(String)                  // chemin relatif, au plus 4 par seconde
    case nodeModules(DossierNodeModules)         // `node_modules` de projet termine ou interrompu
}

/// Un `node_modules` de projet releve pendant le parcours (spec 6, 8.1, 8.4).
public struct DossierNodeModules: Identifiable, Equatable, Sendable {
    public let id: String       // meme forme d'id que les noeuds (chemin normalise)
    public let url: URL
    public let taille: Int64
    public let complet: Bool    // false si non termine (annulation)
}

/// Jeton d'annulation partage entre le demandeur et le fil du parcours.
public final class JetonAnnulation: @unchecked Sendable {
    private let verrou = NSLock()
    private var annule = false

    public init() {}

    public func annuler() {
        verrou.lock(); annule = true; verrou.unlock()
    }

    public var estAnnule: Bool {
        verrou.lock(); defer { verrou.unlock() }
        return annule
    }
}

/// Parcours synchrone d'une racine (le dossier personnel par defaut) :
/// espace alloue, fichiers reguliers, liens jamais suivis, jamais d'autre volume.
public struct Parcoureur: Sendable {
    public static let seuil: Int64 = 100_000_000
    public static let nonParcourus = ["Library/CloudStorage", "Library/Mobile Documents"]
    /// Nom affiche du noeud qui cumule les elements sous le seuil.
    static var nomAutres: String { tr("Autres éléments", "Other items") }
    /// Intervalle minimal entre deux `.dossierCourant` (4 par seconde au plus).
    static let intervalle: Duration = .milliseconds(250)

    static let cles: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
                                         .isRegularFileKey, .totalFileAllocatedSizeKey,
                                         .volumeIdentifierKey]

    static let clesEnsemble = Set(cles)

    public let racine: URL
    let seuil: Int64
    let horloge: @Sendable () -> ContinuousClock.Instant

    public init(racine: URL = URL(fileURLWithPath: NSHomeDirectory()), seuil: Int64 = Parcoureur.seuil) {
        self.init(racine: racine, seuil: seuil, horloge: { ContinuousClock.now })
    }

    /// Horloge injectable pour tester la limitation de `.dossierCourant`.
    init(racine: URL, seuil: Int64, horloge: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.racine = racine
        self.seuil = seuil
        self.horloge = horloge
    }

    /// Synchrone. Rend la racine complete (ou partielle, etat .incomplet, si annule).
    public func parcourir(jeton: JetonAnnulation, evenement: @Sendable (EvenementParcours) -> Void) -> Noeud {
        withoutActuallyEscaping(evenement) { emettre in
            Session(parcoureur: self, jeton: jeton, emettre: emettre).parcourirRacine()
        }
    }
}

/// Petits fichiers d'un dossier, cumules sans creer de noeud.
private struct Petits {
    var cumul: Int64 = 0
    var nombre = 0
    mutating func ajouter(_ taille: Int64) { cumul += taille; nombre += 1 }
    func noeud(url: URL, id: String) -> Noeud {
        Noeud(id: id + "#autres", url: url, nom: Parcoureur.nomAutres, genre: .autres(nombre: nombre),
              taille: cumul, etat: .complet, minimum: false, enfants: [])
    }
}

/// Etat d'un parcours : vit le temps d'un appel a `parcourir`, sur un seul fil.
private final class Session {
    let p: Parcoureur
    let jeton: JetonAnnulation
    let emettre: (EvenementParcours) -> Void
    let racineId: String
    var volume: (NSCopying & NSObjectProtocol)?
    var dernierSignal: ContinuousClock.Instant?

    init(parcoureur: Parcoureur, jeton: JetonAnnulation, emettre: @escaping (EvenementParcours) -> Void) {
        self.p = parcoureur
        self.jeton = jeton
        self.emettre = emettre
        self.racineId = CheminsEspaceDisque.normalise(parcoureur.racine)
    }

    enum Listing { case entrees([URL]), absent, echec(EtatNoeud) }
    enum Entree { case feuille(Noeud), dossier(url: URL, id: String, nom: String, paquet: Bool) }

    // MARK: - Racine

    func parcourirRacine() -> Noeud {
        let url = p.racine
        let nom = url.lastPathComponent
        volume = (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier
        if jeton.estAnnule { return vide(url: url, id: racineId, nom: nom, genre: .dossier, etat: .incomplet) }

        let urls: [URL]
        switch lister(url) {
        case .entrees(let u): urls = u
        case .absent: return vide(url: url, id: racineId, nom: nom, genre: .dossier, etat: .illisible)
        case .echec(let etat): return vide(url: url, id: racineId, nom: nom, genre: .dossier, etat: etat)
        }

        var enfants: [Noeud] = []
        var aParcourir: [(url: URL, id: String, nom: String, paquet: Bool)] = []
        for u in urls {
            if jeton.estAnnule { return assembler(url: url, id: racineId, nom: nom, etat: .incomplet, enfants: enfants) }
            switch classer(u, parentId: racineId) {
            case nil: continue
            case .feuille(let n)?: enfants.append(n)
            case let .dossier(du, did, dnom, paquet)?: aParcourir.append((du, did, dnom, paquet))
            }
        }

        emettre(.debut(enfants: aParcourir.map {
            vide(url: $0.url, id: $0.id, nom: $0.nom, genre: $0.paquet ? .paquet : .dossier, etat: .enCours)
        }))

        let total = aParcourir.count
        var annule = false
        for (i, d) in aParcourir.enumerated() {
            let genre: GenreNoeud = d.paquet ? .paquet : .dossier
            if annule || jeton.estAnnule {
                annule = true
                enfants.append(vide(url: d.url, id: d.id, nom: d.nom, genre: genre, etat: .incomplet))
                continue
            }
            guard let n = parcourirDossier(d.url, id: d.id, nom: d.nom, paquet: d.paquet, releve: true) else {
                // Disparu en cours de route : compte pour la progression, absent de l'arbre.
                emettre(.enfantTermine(vide(url: d.url, id: d.id, nom: d.nom, genre: genre, etat: .complet),
                                       termines: i + 1, total: total))
                continue
            }
            enfants.append(n)
            if n.etat == .incomplet { annule = true; continue }
            emettre(.enfantTermine(n, termines: i + 1, total: total))
        }
        return assembler(url: url, id: racineId, nom: nom, etat: annule ? .incomplet : .complet, enfants: enfants)
    }

    // MARK: - Dossiers

    /// Rend nil si le dossier a disparu pendant le parcours.
    /// `releve` : faux sous un paquet ou sous un `node_modules` (seul le premier rang est releve).
    func parcourirDossier(_ url: URL, id: String, nom: String, paquet: Bool, releve: Bool) -> Noeud? {
        let estNodeModules = releve && !paquet && nom == "node_modules"
        let n = mesurerDossier(url, id: id, nom: nom, paquet: paquet,
                               releveEnfants: releve && !paquet && !estNodeModules)
        if estNodeModules, let n { relever(n) }
        return n
    }

    /// Emet `.nodeModules` sauf zone d'outil (cache de premier niveau, `Library`, `.app`),
    /// dossier refuse ou illisible, ou interrompu avant d'avoir rien mesure.
    /// Interrompu, ou descendant refuse ou illisible (taille minimale) : `complet` faux.
    func relever(_ n: Noeud) {
        guard n.etat == .complet || n.etat == .incomplet else { return }
        if n.etat == .incomplet, n.taille == 0 { return }
        let composants = relatif(n.id).split(separator: "/").map(String.init)
        if ReconnaisseurExplorateur.estZoneOutil(composants: composants) { return }
        emettre(.nodeModules(DossierNodeModules(id: n.id, url: n.url, taille: n.taille,
                                                complet: n.etat == .complet && !n.minimum)))
    }

    func mesurerDossier(_ url: URL, id: String, nom: String, paquet: Bool, releveEnfants: Bool) -> Noeud? {
        let genre: GenreNoeud = paquet ? .paquet : .dossier
        signaler(relatif(id))
        if jeton.estAnnule { return vide(url: url, id: id, nom: nom, genre: genre, etat: .incomplet) }

        let urls: [URL]
        switch lister(url) {
        case .entrees(let u): urls = u
        case .absent: return nil
        case .echec(let etat): return vide(url: url, id: id, nom: nom, genre: genre, etat: etat)
        }

        var enfants: [Noeud] = []
        var petits = Petits()
        var annule = false
        for u in urls {
            if jeton.estAnnule { annule = true; break }
            switch classer(u, parentId: id) {
            case nil: continue
            case .feuille(let n)?:
                // Petit fichier : fondu tout de suite, sans creer de noeud.
                if n.genre == .fichier, n.taille < p.seuil { petits.ajouter(n.taille) } else { enfants.append(n) }
            case let .dossier(du, did, dnom, dpaquet)?:
                guard let n = parcourirDossier(du, id: did, nom: dnom, paquet: dpaquet,
                                               releve: releveEnfants) else { continue }
                enfants.append(n)
                if n.etat == .incomplet { annule = true; break }
            }
            if annule { break }
        }
        let etat: EtatNoeud = annule ? .incomplet : .complet
        if paquet {
            // Mesure comme un dossier, presente comme un seul element.
            if petits.nombre > 0 { enfants.append(petits.noeud(url: url, id: id)) }
            let n = Noeud.assembler(id: id, url: url, nom: nom, genre: .paquet, etat: etat, enfants: enfants)
            return Noeud(id: id, url: url, nom: nom, genre: .paquet, taille: n.taille,
                         etat: etat, minimum: n.minimum, enfants: [])
        }
        return assembler(url: url, id: id, nom: nom, etat: etat, enfants: enfants, petits: petits)
    }

    func lister(_ url: URL) -> Listing {
        do {
            return .entrees(try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: Parcoureur.cles, options: []))
        } catch {
            if CheminsEspaceDisque.est(error, absente: true) { return .absent }
            return .echec(CheminsEspaceDisque.est(error, absente: false) ? .accesRefuse : .illisible)
        }
    }

    /// Classe une entree ; nil = ignoree (lien, autre volume, ni dossier ni fichier regulier, disparue).
    func classer(_ url: URL, parentId: String) -> Entree? {
        guard let v = try? url.resourceValues(forKeys: Parcoureur.clesEnsemble) else { return nil }
        if v.isSymbolicLink == true { return nil }
        let nom = url.lastPathComponent
        let id = parentId == "/" ? "/" + nom : parentId + "/" + nom
        if v.isDirectory == true {
            if let ref = volume, let vol = v.volumeIdentifier, !vol.isEqual(ref) { return nil }
            if Parcoureur.nonParcourus.contains(relatif(id)) {
                return .feuille(vide(url: url, id: id, nom: nom, genre: .nuage, etat: .complet))
            }
            return .dossier(url: url, id: id, nom: nom, paquet: v.isPackage == true)
        }
        guard v.isRegularFile == true else { return nil }
        return .feuille(Noeud(id: id, url: url, nom: nom, genre: .fichier,
                              taille: Int64(v.totalFileAllocatedSize ?? 0),
                              etat: .complet, minimum: false, enfants: []))
    }

    // MARK: - Elagage et construction

    /// Dossier termine (ou interrompu) : enfants sous le seuil fondus dans « Autres elements ».
    /// Toujours gardes : au-dessus du seuil, `minimum` (refus, illisible, incomplet ou
    /// descendant tel, sinon le « >= » perdrait sa cause) et `.nuage`.
    func assembler(url: URL, id: String, nom: String, etat: EtatNoeud, enfants: [Noeud],
                   petits: Petits = Petits()) -> Noeud {
        var gardes: [Noeud] = []
        var cumul: Int64 = petits.cumul
        var nombre = petits.nombre
        for e in enfants {
            if e.taille >= p.seuil || e.minimum || e.genre == .nuage {
                gardes.append(e)
            } else {
                cumul += e.taille
                nombre += 1
            }
        }
        if nombre > 0 {
            gardes.append(Noeud(id: id + "#autres", url: url, nom: Parcoureur.nomAutres,
                                genre: .autres(nombre: nombre), taille: cumul,
                                etat: .complet, minimum: false, enfants: []))
        }
        return Noeud.assembler(id: id, url: url, nom: nom, genre: .dossier, etat: etat, enfants: gardes)
    }

    func vide(url: URL, id: String, nom: String, genre: GenreNoeud, etat: EtatNoeud) -> Noeud {
        Noeud(id: id, url: url, nom: nom, genre: genre, taille: 0, etat: etat,
              minimum: etat != .complet, enfants: [])
    }

    // MARK: - Progression

    func relatif(_ id: String) -> String {
        if id == racineId { return "" }
        let prefixe = racineId == "/" ? "/" : racineId + "/"
        return id.hasPrefix(prefixe) ? String(id.dropFirst(prefixe.count)) : id
    }

    /// `.dossierCourant` au plus une fois par `intervalle`.
    func signaler(_ chemin: String) {
        let t = p.horloge()
        if let d = dernierSignal, d.duration(to: t) < Parcoureur.intervalle { return }
        dernierSignal = t
        emettre(.dossierCourant(chemin))
    }
}
