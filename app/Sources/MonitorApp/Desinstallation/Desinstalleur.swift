import Foundation
import MonitorCore

/// Un element qui n'a pas pu etre mis a la Corbeille, avec sa raison affichable.
public struct ElementBilan: Equatable, Sendable {
    public let chemin: String
    public let raison: String

    public init(chemin: String, raison: String) {
        self.chemin = chemin
        self.raison = raison
    }
}

/// Bilan d'une desinstallation (spec 6.4, 9.4).
public struct BilanDesinstallation: Equatable, Sendable {
    /// Elements effectivement deplaces, l'app comprise.
    public let deplaces: Int
    public let echecs: [ElementBilan]
    /// Un .plist de service a effectivement ete deplace.
    public let redemarrageConseille: Bool
    /// Au moins un element systeme a effectivement ete deplace.
    public let elementsSystemeDeplaces: Bool

    public init(deplaces: Int, echecs: [ElementBilan], redemarrageConseille: Bool,
                elementsSystemeDeplaces: Bool) {
        self.deplaces = deplaces
        self.echecs = echecs
        self.redemarrageConseille = redemarrageConseille
        self.elementsSystemeDeplaces = elementsSystemeDeplaces
    }

    /// Jamais vrai si un seul element a echoue, l'app comprise.
    public var complete: Bool { echecs.isEmpty }

    public var message: String {
        var phrases: [String] = []
        if complete {
            // Complet : l'app est parmi les deplaces, le reste sont les traces.
            let traces = max(deplaces - 1, 0)
            phrases.append(traces == 0
                ? tr("L'application a été déplacée dans la Corbeille.", "The app was moved to the Trash.")
                : tr("L'application et \(traces) \(Self.elements(traces)) ont été déplacés dans la Corbeille.",
                     "The app and \(traces) \(traces > 1 ? "leftovers" : "leftover") were moved to the Trash."))
        } else {
            let e = echecs.count
            phrases.append(tr("\(deplaces) \(Self.elements(deplaces)) \(deplaces > 1 ? "déplacés" : "déplacé"), "
                              + "\(e) \(e > 1 ? "échecs" : "échec").",
                              "\(deplaces) \(deplaces > 1 ? "items" : "item") moved, "
                              + "\(e) \(e > 1 ? "failures" : "failure")."))
        }
        if redemarrageConseille { phrases.append(tr("Redémarrez le Mac pour arrêter ses services.", "Restart your Mac to stop its services.")) }
        phrases.append(tr("L'espace sera libéré quand vous viderez la Corbeille.", "The space is freed when you empty the Trash."))
        if elementsSystemeDeplaces {
            phrases.append(tr("Pour les éléments système, videz-la depuis le Finder : il demandera votre mot de passe.",
                              "For system items, empty it from the Finder: it will ask for your password."))
        }
        return phrases.joined(separator: " ")
    }

    private static func elements(_ n: Int) -> String { n > 1 ? "éléments" : "élément" }
}

public enum IssueDesinstallation: Equatable, Sendable {
    /// L'arret des processus a refuse : rien n'a ete deplace.
    case arretRefuse(String)
    case bilan(BilanDesinstallation)
}

/// Orchestration de la desinstallation (spec 6, 9.3, 9.4, 9.5) : arret des
/// processus, reverification de chaque chemin juste avant son deplacement,
/// Corbeille un par un pour le compte, un seul lot Finder pour le systeme,
/// puis bilan honnete. Ordre (spec 9.11) : l'app d'abord ; ses traces ne sont
/// retirees que si l'app est effectivement partie.
///
/// Toutes les dependances qui touchent au systeme sont injectees : aucun
/// test ne deplace un vrai fichier, ne lance osascript ni n'arrete un processus.
public struct Desinstalleur: Sendable {
    static var raisonChange: String { tr("a changé depuis la recherche", "changed since the search") }
    static var raisonLienSysteme: String {
        tr("lien système non déplacé — à retirer à la main", "system link not moved — remove it by hand")
    }
    static var raisonCheminRefuse: String { tr("chemin refusé", "path refused") }
    static var raisonToujoursPresent: String { tr("toujours présent", "still there") }
    static var raisonAppRestee: String { tr("non tentée : l'application est restée", "not tried: the app is still there") }

    private let recherche: RechercheTraces
    private let arret: ArretApplication
    private let corbeille: Corbeille
    private let lot: CorbeilleLot
    private let existe: @Sendable (URL) -> Bool

    /// `existe` sert a relire le sort de chaque element systeme apres le lot
    /// Finder (un echec du lot peut etre partiel) ; sans suivre les liens.
    public init(recherche: RechercheTraces, arret: ArretApplication,
                corbeille: Corbeille = CorbeilleSysteme(), lot: CorbeilleLot = CorbeilleFinder(),
                existe: @escaping @Sendable (URL) -> Bool = Desinstalleur.existeReel) {
        self.recherche = recherche
        self.arret = arret
        self.corbeille = corbeille
        self.lot = lot
        self.existe = existe
    }

    /// Existence sans suivre de lien (lstat) : un lien casse existe. Seule une
    /// absence constatee compte comme partie ; une erreur de lecture (acces
    /// refuse) laisse l'element present, donc en echec, jamais revendique.
    @Sendable
    public static func existeReel(_ url: URL) -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch {
            return !CheminsEspaceDisque.est(error, absente: true)
        }
    }

    /// Un element a deplacer, deja reverifie.
    private struct Element {
        let url: URL
        let estService: Bool
        let estLien: Bool
    }

    /// Synchrone et bloquant (arret des processus, mot de passe du Finder) :
    /// a appeler hors du fil principal.
    public func desinstaller(_ app: ApplicationInstallee, traces: [Trace]) -> IssueDesinstallation {
        switch arret.arreter(app) {
        case .refus(let message): return .arretRefuse(message)
        case .aucunProcessus, .arretee: break
        }

        var deplaces = 0
        var echecs: [ElementBilan] = []
        var redemarrage = false
        var systemeDeplace = false

        // Partition. Les elements du compte sont reverifies juste avant
        // chacun de leurs deplacements ; ceux du systeme juste avant le lot.
        let appElement = Element(url: app.url, estService: false, estLien: false)
        let verifierApp = { self.appInchangee(app) }
        var compte: [(element: Element, verifier: () -> Bool)] = []
        var systeme: [(element: Element, verifier: () -> Bool)] = []
        if !app.appartientAUtilisateur {
            systeme.append((appElement, verifierApp))
        }
        for trace in traces {
            let element = Element(url: trace.url, estService: trace.estService, estLien: trace.estLien)
            let verifier = { self.traceInchangee(trace) }
            switch trace.portee {
            case .compte: compte.append((element, verifier))
            case .systeme: systeme.append((element, verifier))
            }
        }

        // Compte : un par un ; un echec n'arrete pas les suivants.
        func jeterCompte(_ liste: [(element: Element, verifier: () -> Bool)]) -> Bool {
            var tousDeplaces = true
            for (element, verifier) in liste {
                guard verifier() else {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: Self.raisonChange))
                    tousDeplaces = false
                    continue
                }
                do {
                    try corbeille.jeter(element.url)
                    deplaces += 1
                    if element.estService { redemarrage = true }
                } catch {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: error.localizedDescription))
                    tousDeplaces = false
                }
            }
            return tousDeplaces
        }

        // Ruling 11 : aucune trace n'est retiree tant que l'app reste.
        func ecarter(_ liste: [(element: Element, verifier: () -> Bool)]) {
            for (element, _) in liste {
                echecs.append(ElementBilan(chemin: element.url.path, raison: Self.raisonAppRestee))
            }
        }

        // Systeme : reverification de tous, puis un seul appel au Finder.
        func jeterSysteme() {
            var lotAJeter: [Element] = []
            for (element, verifier) in systeme {
                guard verifier() else {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: Self.raisonChange))
                    continue
                }
                // Ruling 6 : jamais de lien au Finder (on ne sait pas s'il le suit).
                if element.estLien || CheminsEspaceDisque.estLienSymbolique(element.url) {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: Self.raisonLienSysteme))
                    continue
                }
                // Le lot refuserait tout entier un chemin trop court : on l'ecarte seul.
                guard element.url.pathComponents.count >= 3 else {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: Self.raisonCheminRefuse))
                    continue
                }
                lotAJeter.append(element)
            }
            guard !lotAJeter.isEmpty else { return }
            let resultat = lot.jeterLot(lotAJeter.map(\.url))
            // Ruling 7 : le sort de chaque element est relu sur le disque,
            // l'echec du lot pouvant etre partiel.
            let raison: String
            switch resultat {
            case .success: raison = Self.raisonToujoursPresent
            case .failure(let echec): raison = Self.raison(echec)
            }
            for element in lotAJeter {
                if existe(element.url) {
                    echecs.append(ElementBilan(chemin: element.url.path, raison: raison))
                } else {
                    deplaces += 1
                    systemeDeplace = true
                    if element.estService { redemarrage = true }
                }
            }
        }

        if app.appartientAUtilisateur {
            // L'app d'abord par la Corbeille ; ses traces, du compte puis du
            // systeme, seulement si elle est partie (pas de mot de passe demande sinon).
            if jeterCompte([(appElement, verifierApp)]) {
                _ = jeterCompte(compte)
                jeterSysteme()
            } else {
                ecarter(compte)
                ecarter(systeme)
            }
        } else {
            // L'app part avec le lot Finder ; ses traces du compte seulement
            // si elle n'existe plus apres le lot (mot de passe annule, refus...).
            jeterSysteme()
            if existe(app.url) {
                ecarter(compte)
            } else {
                _ = jeterCompte(compte)
            }
        }

        return .bilan(BilanDesinstallation(deplaces: deplaces, echecs: echecs,
                                           redemarrageConseille: redemarrage,
                                           elementsSystemeDeplaces: systemeDeplace))
    }

    static func raison(_ echec: EchecLot) -> String {
        switch echec {
        case .autorisationRefusee:
            return tr("autorisation de piloter le Finder refusée", "permission to control the Finder was denied")
        case .annule: return tr("annulé", "cancelled")
        case .echec(let message): return message
        }
    }

    // MARK: - Reverification

    /// Type de l'element lui-meme, sans suivre de lien (lstat).
    private static func type(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// L'app existe, est un dossier `.app` (pas un lien), et porte toujours
    /// le meme identifiant de bundle.
    private func appInchangee(_ app: ApplicationInstallee) -> Bool {
        guard app.url.pathExtension == "app", Self.type(app.url) == .typeDirectory else { return false }
        guard let attendu = app.identifiant else { return true }
        // Lecture directe de l'Info.plist : `Bundle` garde un cache par chemin.
        let info = app.url.appendingPathComponent("Contents/Info.plist")
        guard let donnees = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: donnees, format: nil)
                as? [String: Any]
        else { return false }
        return plist["CFBundleIdentifier"] as? String == attendu
    }

    /// Toujours directement dans le meme emplacement, de la meme portee, et
    /// de la meme nature (fichier, dossier ou lien).
    private func traceInchangee(_ trace: Trace) -> Bool {
        guard let lieu = recherche.estDansUnEmplacement(trace.url),
              lieu.portee == trace.portee, lieu.emplacement == trace.emplacement,
              let type = Self.type(trace.url)
        else { return false }
        let estLien = type == .typeSymbolicLink
        let estDossier = type == .typeDirectory
        return estLien == trace.estLien && estDossier == trace.estDossier
    }
}
