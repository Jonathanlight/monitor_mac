import Foundation
import MonitorCore

/// Racine d'une trace : le compte (`~`) ou le systeme (`/`).
public enum Portee: Equatable, Sendable { case compte, systeme }

/// Sure : cochee par defaut. A verifier : decochee, avec la raison affichee.
public enum Confiance: Equatable, Sendable { case sure, aVerifier(String) }

/// Un element directement dans un des emplacements du §5.
public struct Trace: Identifiable, Equatable, Sendable {
    public let id: String          // chemin normalise (parent resolu + nom, l'element n'est jamais suivi)
    public let url: URL            // chemin tel que liste, non resolu
    public let emplacement: String // ex. "Library/Caches"
    public let portee: Portee
    public let confiance: Confiance
    public let estService: Bool    // .plist sous LaunchAgents/LaunchDaemons
    public let estLien: Bool
    public let estDossier: Bool
    /// Sure et dans le compte : un element systeme n'est jamais coche
    /// d'office (Ruling 8), quelle que soit la confiance.
    public var cocheeParDefaut: Bool { confiance == .sure && portee == .compte }

    public init(id: String, url: URL, emplacement: String, portee: Portee, confiance: Confiance,
                estService: Bool, estLien: Bool, estDossier: Bool) {
        self.id = id
        self.url = url
        self.emplacement = emplacement
        self.portee = portee
        self.confiance = confiance
        self.estService = estService
        self.estLien = estLien
        self.estDossier = estDossier
    }
}

/// Emplacement present mais non listable (refus de macOS, ou emplacement lie jamais suivi).
public struct EmplacementIllisible: Equatable, Sendable {
    public let chemin: String
    public let portee: Portee
    public let accesRefuse: Bool

    public init(chemin: String, portee: Portee, accesRefuse: Bool) {
        self.chemin = chemin
        self.portee = portee
        self.accesRefuse = accesRefuse
    }
}

public struct ResultatRecherche: Equatable, Sendable {
    public let traces: [Trace]
    public let illisibles: [EmplacementIllisible]
    public let autreCopieInstallee: Bool

    public init(traces: [Trace], illisibles: [EmplacementIllisible], autreCopieInstallee: Bool) {
        self.traces = traces
        self.illisibles = illisibles
        self.autreCopieInstallee = autreCopieInstallee
    }
}

/// Recherche des traces d'une application (spec §5, §9.1, §9.2, §9.6, §9.7).
///
/// Un seul niveau sous chaque emplacement, jamais en profondeur. Correspondance
/// exacte sur le nom de l'element, sensible a la casse (les identifiants de bundle
/// macOS sont stables en casse) : egalite ou prefixe suivi d'un point, jamais une
/// sous-chaine. Les comparaisons de String Swift sont faites a equivalence
/// canonique Unicode pres (NFC/NFD), ce qui couvre les noms d'app accentues.
public struct RechercheTraces: Sendable {
    public static let emplacementsCompte: [String] = [
        "Library/Application Support",
        "Library/Caches",
        "Library/Preferences",
        "Library/Containers",
        "Library/Group Containers",
        "Library/Saved Application State",
        "Library/Logs",
        "Library/HTTPStorages",
        "Library/WebKit",
        "Library/Cookies",
        "Library/LaunchAgents",
    ]

    public static let emplacementsSysteme: [String] = [
        "Library/Application Support",
        "Library/Caches",
        "Library/Preferences",
        "Library/Logs",
        "Library/LaunchAgents",
        "Library/LaunchDaemons",
        "Library/PrivilegedHelperTools",
    ]

    static let groupContainers = "Library/Group Containers"
    static let emplacementsServices: Set<String> = ["Library/LaunchAgents", "Library/LaunchDaemons"]

    static var raisonMemeNom: String { tr("même nom que l'app", "same name as the app") }
    static var raisonEditeur: String { tr("conteneur partagé par l'éditeur", "container shared by the publisher") }
    static var raisonAutreCopie: String {
        tr("une autre copie de cette app reste installée ; ses réglages sont partagés",
           "another copy of this app stays installed; its settings are shared")
    }
    static var raisonIdentifiantInhabituel: String { tr("identifiant inhabituel", "unusual identifier") }
    static var raisonSignature: String { tr("signature de l'app non vérifiée", "app signature not verified") }
    static func raisonImbrique(_ nom: String) -> String {
        tr("appartient peut-être à \(nom)", "may belong to \(nom)")
    }

    private let racineCompte: URL
    private let racineSysteme: URL

    public init(racineCompte: URL, racineSysteme: URL = URL(fileURLWithPath: "/")) {
        self.racineCompte = racineCompte
        self.racineSysteme = racineSysteme
    }

    private var zones: [(racine: URL, portee: Portee, emplacements: [String])] {
        [(racineCompte, .compte, Self.emplacementsCompte),
         (racineSysteme, .systeme, Self.emplacementsSysteme)]
    }

    // MARK: - Recherche

    /// Parcours disque : a appeler hors du thread principal.
    public func rechercher(pour app: ApplicationInstallee, toutes: [ApplicationInstallee]) -> ResultatRecherche {
        let identifiant = app.identifiant.flatMap { $0.isEmpty ? nil : $0 }
        let autres = toutes.filter { $0.id != app.id }
        let autreCopie = identifiant.map { id in autres.contains { $0.identifiant == id } } ?? false

        var traces: [Trace] = []
        var illisibles: [EmplacementIllisible] = []
        for zone in zones {
            for emplacement in zone.emplacements {
                let dossier = zone.racine.appendingPathComponent(emplacement, isDirectory: true)
                // Emplacement (ou Library) lie : jamais suivi, signale comme illisible.
                if contientUnLien(racine: zone.racine, emplacement: emplacement) {
                    illisibles.append(EmplacementIllisible(chemin: dossier.path, portee: zone.portee,
                                                           accesRefuse: false))
                    continue
                }
                let entrees: [URL]
                do {
                    entrees = try FileManager.default.contentsOfDirectory(
                        at: dossier, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                } catch {
                    if CheminsEspaceDisque.est(error, absente: true) { continue }
                    illisibles.append(EmplacementIllisible(
                        chemin: dossier.path, portee: zone.portee,
                        accesRefuse: CheminsEspaceDisque.est(error, absente: false)))
                    continue
                }
                let parentNormalise = CheminsEspaceDisque.normalise(dossier)
                let groupe = emplacement == Self.groupContainers
                for entree in entrees.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let nom = entree.lastPathComponent
                    // Elements d'Apple : jamais listes, quelle que soit l'app.
                    if Self.estNomApple(nom) { continue }
                    guard var confiance = confiance(nom: nom, groupe: groupe, app: app,
                                                    identifiant: identifiant, autres: autres)
                    else { continue }
                    if autreCopie { confiance = .aVerifier(Self.raisonAutreCopie) }
                    let valeurs = try? entree.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    let estLien = valeurs.map { $0.isSymbolicLink == true }
                        ?? CheminsEspaceDisque.estLienSymbolique(entree)
                    traces.append(Trace(
                        id: parentNormalise + "/" + nom,
                        url: dossier.appendingPathComponent(nom),
                        emplacement: emplacement,
                        portee: zone.portee,
                        confiance: confiance,
                        estService: Self.emplacementsServices.contains(emplacement) && entree.pathExtension.lowercased() == "plist",
                        estLien: estLien,
                        estDossier: valeurs?.isDirectory == true && !estLien))
                }
            }
        }
        return ResultatRecherche(traces: traces, illisibles: illisibles, autreCopieInstallee: autreCopie)
    }

    /// Regle sure du §5 / §9.7 pour un identifiant donne.
    private static func correspondSure(_ nom: String, identifiant: String, groupe: Bool) -> Bool {
        if nom == identifiant || nom.hasPrefix(identifiant + ".") { return true }
        if groupe {
            let g = "group." + identifiant
            return nom == g || nom.hasPrefix(g + ".")
        }
        return false
    }

    /// Au moins 3 composants non vides separes par des points, chacun en [A-Za-z0-9-].
    static func estIdentifiantBienForme(_ identifiant: String) -> Bool {
        let composants = identifiant.split(separator: ".", omittingEmptySubsequences: false)
        guard composants.count >= 3 else { return false }
        return composants.allSatisfy { composant in
            !composant.isEmpty && composant.unicodeScalars.allSatisfy { c in
                ("a"..."z").contains(c) || ("A"..."Z").contains(c) || ("0"..."9").contains(c) || c == "-"
            }
        }
    }

    /// `com.apple`, `com.apple.*`, `group.com.apple.*`, sans egard a la casse.
    static func estNomApple(_ nom: String) -> Bool {
        let n = nom.lowercased()
        return n == "com.apple" || n.hasPrefix("com.apple.") || n.hasPrefix("group.com.apple.")
    }

    private func confiance(nom: String, groupe: Bool, app: ApplicationInstallee,
                           identifiant: String?, autres: [ApplicationInstallee]) -> Confiance? {
        if let identifiant, Self.correspondSure(nom, identifiant: identifiant, groupe: groupe) {
            // §9.1 : correspond aussi a l'identifiant plus long d'une autre app installee.
            let proprietaire = autres
                .filter { autre in
                    guard let id = autre.identifiant, id.count > identifiant.count else { return false }
                    return Self.correspondSure(nom, identifiant: id, groupe: groupe)
                }
                .max { ($0.identifiant?.count ?? 0) < ($1.identifiant?.count ?? 0) }
            // Identifiant seulement declare : n'importe quelle app peut se
            // dire com.autre.editeur (Ruling 8). Passe avant les autres raisons,
            // apres « autre copie » (appliquee par l'appelant).
            guard app.signatureVerifiee else { return .aVerifier(Self.raisonSignature) }
            // Identifiant mal forme (ex. "com", "com.google") : prefixe trop large.
            guard Self.estIdentifiantBienForme(identifiant) else {
                return .aVerifier(Self.raisonIdentifiantInhabituel)
            }
            if let proprietaire { return .aVerifier(Self.raisonImbrique(proprietaire.nom)) }
            return .sure
        }
        if !app.nom.isEmpty && nom == app.nom { return .aVerifier(Self.raisonMemeNom) }
        if groupe, let team = app.teamID, !team.isEmpty, nom.hasPrefix(team + ".") {
            return .aVerifier(Self.raisonEditeur)
        }
        return nil
    }

    // MARK: - Reverification

    /// Le chemin est-il directement (un niveau) dans un emplacement autorise ? Sert aussi a la reverification (Task 5).
    ///
    /// Comparaison lexicale du parent (chemin standardise, sans resoudre de lien)
    /// avec chaque emplacement, sous la racine telle que donnee ou normalisee.
    /// L'element lui-meme n'est jamais resolu (il peut etre un lien) ; en revanche
    /// aucun composant entre la racine et le parent ne doit etre un lien.
    public func estDansUnEmplacement(_ url: URL) -> (portee: Portee, emplacement: String)? {
        // Aucun "." ni ".." : un repli lexical pourrait traverser un lien
        // que le noyau, lui, suivrait.
        guard !url.pathComponents.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let chemin = url.standardizedFileURL
        let nom = chemin.lastPathComponent
        guard !nom.isEmpty, nom != "/", nom != ".", nom != ".." else { return nil }
        let parent = chemin.deletingLastPathComponent().standardizedFileURL.path
        for zone in zones {
            let formes = [zone.racine.standardizedFileURL,
                          URL(fileURLWithPath: CheminsEspaceDisque.normalise(zone.racine), isDirectory: true)]
            for racine in formes {
                for emplacement in zone.emplacements
                where racine.appendingPathComponent(emplacement).standardizedFileURL.path == parent {
                    return contientUnLien(racine: racine, emplacement: emplacement)
                        ? nil : (zone.portee, emplacement)
                }
            }
        }
        return nil
    }

    /// Vrai si un composant de `emplacement` sous `racine` (ex. Library, puis
    /// Library/Caches) est un lien symbolique. La racine elle-meme est injectee
    /// et de confiance.
    private func contientUnLien(racine: URL, emplacement: String) -> Bool {
        var courant = racine
        for composant in emplacement.split(separator: "/") {
            courant = courant.appendingPathComponent(String(composant))
            if CheminsEspaceDisque.estLienSymbolique(courant) { return true }
        }
        return false
    }
}
