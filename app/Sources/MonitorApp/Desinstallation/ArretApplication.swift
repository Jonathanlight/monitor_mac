import AppKit
import Darwin
import Foundation
import MonitorCore

/// Issue de l'arret des processus d'une application avant sa desinstallation.
public enum IssueArret: Equatable, Sendable {
    /// Aucun processus ne tournait depuis le paquet.
    case aucunProcessus
    /// Tous les processus du paquet sont partis.
    case arretee
    /// Un processus a refuse ou survit : message affichable. Rien ne doit
    /// etre deplace (spec 9.5).
    case refus(String)
}

/// Arrete tous les processus dont l'executable vit dans le paquet `.app` :
/// l'app principale, ses helpers, ses services XPC embarques (spec 6.2, 9.5).
///
/// Ordre : demande de fermeture polie a l'executable principal, attente
/// bornee, puis `KillAction` sur chaque restant — ses refus s'appliquent tels
/// quels. Enfin une relecture : un survivant est un refus, quoi qu'ait
/// annonce `KillAction`. Ce composant ne revendique jamais un arret qu'il
/// n'a pas constate.
///
/// Toutes les dependances qui touchent au systeme sont injectees : aucun
/// test ne liste, ne ferme ni ne signale un vrai processus.
public struct ArretApplication: Sendable {

    /// Intervalle de sondage pendant l'attente bornee.
    static let intervalleSondage: TimeInterval = 0.25

    private let processus: @Sendable () -> [(pid: Int32, chemin: String)]
    private let demanderFermeture: @Sendable (Int32) -> Void
    private let echantillon: @Sendable (Int32) -> ProcessSample?
    private let arret: KillAction
    private let attente: TimeInterval
    private let horloge: @Sendable () -> Date
    private let pause: @Sendable (TimeInterval) -> Void

    public init(processus: @escaping @Sendable () -> [(pid: Int32, chemin: String)] = ArretApplication.processusReels,
                demanderFermeture: @escaping @Sendable (Int32) -> Void = ArretApplication.fermetureReelle,
                echantillon: @escaping @Sendable (Int32) -> ProcessSample? = ArretApplication.echantillonReel,
                arret: KillAction = .reelle(),
                attente: TimeInterval = 10,
                horloge: @escaping @Sendable () -> Date = Date.init,
                pause: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.processus = processus
        self.demanderFermeture = demanderFermeture
        self.echantillon = echantillon
        self.arret = arret
        self.attente = attente
        self.horloge = horloge
        self.pause = pause
    }

    /// Synchrone et bloquant (jusqu'a `attente`, plus les delais de
    /// `KillAction`) : a appeler hors du fil principal.
    public func arreter(_ app: ApplicationInstallee) -> IssueArret {
        let paquet = Self.normalise(app.url.path)
        let initiaux = dansLePaquet(paquet)
        guard !initiaux.isEmpty else { return .aucunProcessus }

        // L'executable principal vit directement dans Contents/MacOS ; a
        // defaut (app principale deja partie, helper seul), le premier.
        let dossierMacOS = paquet + "/Contents/MacOS/"
        let principal = initiaux.first {
            $0.chemin.hasPrefix(dossierMacOS)
                && !$0.chemin.dropFirst(dossierMacOS.count).contains("/")
        } ?? initiaux[0]
        demanderFermeture(principal.pid)

        // Attente bornee, mesuree par l'horloge et non par le nombre de
        // pauses : une pause peut durer plus que demande.
        let debut = horloge()
        var restants = dansLePaquet(paquet)
        while !restants.isEmpty && horloge().timeIntervalSince(debut) < attente {
            pause(Self.intervalleSondage)
            restants = dansLePaquet(paquet)
        }

        for p in restants {
            // Pas d'echantillon : le processus est parti entre la liste et
            // la lecture. La relecture finale le confirmera ou non.
            guard let cible = echantillon(p.pid) else { continue }
            switch arret.arreter(cible) {
            case .arrete, .refuse(.disparu):
                // `.disparu` dit que la cible n'existe plus : c'est le but.
                // La relecture finale tranche de toute facon.
                continue
            case .refuse(let refus):
                return .refus(refus.message(pid: p.pid))
            }
        }

        guard dansLePaquet(paquet).isEmpty else {
            return .refus("\(app.nom) est toujours en cours d'exécution.")
        }
        return .arretee
    }

    /// Processus dont l'executable est dans le paquet, par prefixe de
    /// composant entier : `/Applications/Slack Helper.app` n'est pas dans
    /// `/Applications/Slack.app`. Chemins normalises des deux cotes.
    private func dansLePaquet(_ paquet: String) -> [(pid: Int32, chemin: String)] {
        let prefixe = paquet + "/"
        return processus().compactMap { p in
            let chemin = Self.normalise(p.chemin)
            return chemin.hasPrefix(prefixe) ? (pid: p.pid, chemin: chemin) : nil
        }
    }

    /// Meme normalisation que le reste de la desinstallation (liens resolus,
    /// `.`/`..` et doubles separateurs retires), sans separateur final.
    static func normalise(_ chemin: String) -> String {
        let n = CheminsEspaceDisque.normalise(URL(fileURLWithPath: chemin))
        return n.count > 1 && n.hasSuffix("/") ? String(n.dropLast()) : n
    }

    // MARK: - Dependances reelles

    /// Tous les PID visibles et le chemin de leur executable
    /// (`proc_listallpids` + `proc_pidpath`). Un PID dont le chemin est
    /// illisible (autre utilisateur, deja parti) est omis.
    public static func processusReels() -> [(pid: Int32, chemin: String)] {
        let nombre = proc_listallpids(nil, 0)
        guard nombre > 0 else { return [] }
        // Marge : des processus peuvent naitre entre les deux appels.
        var pids = [Int32](repeating: 0, count: Int(nombre) + 64)
        let lus = pids.withUnsafeMutableBytes { tampon in
            proc_listallpids(tampon.baseAddress, Int32(tampon.count))
        }
        guard lus > 0 else { return [] }
        var resultat: [(pid: Int32, chemin: String)] = []
        var tampon = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(lus)) where pid > 0 {
            let longueur = proc_pidpath(pid, &tampon, UInt32(tampon.count))
            guard longueur > 0 else { continue }
            let octets = tampon.prefix(Int(longueur)).map { UInt8(bitPattern: $0) }
            resultat.append((pid: pid, chemin: String(decoding: octets, as: UTF8.self)))
        }
        return resultat
    }

    /// Demande polie : l'app peut sauvegarder, demander confirmation, ou
    /// ignorer. Sans effet sur un processus qui n'est pas une app (helper).
    public static func fermetureReelle(_ pid: Int32) {
        _ = NSRunningApplication(processIdentifier: pid)?.terminate()
    }

    /// Lu comme le fait l'echantillonneur (`ps` sur le PID, spec 9.5).
    public static func echantillonReel(_ pid: Int32) -> ProcessSample? {
        ProcessSampler.echantillon(pid: pid)
    }
}
