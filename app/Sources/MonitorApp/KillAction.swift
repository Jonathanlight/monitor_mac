import Darwin
import Foundation
import MonitorCore

/// Arrete un processus, et refuse de le faire quatre fois sur cinq.
///
/// Les refus sont l'essentiel de ce composant. Un `kill` est irreversible, et
/// la liste sur laquelle l'utilisateur clique a ete mesuree quelques secondes
/// plus tot : entre les deux, le noyau a pu reattribuer le PID. Viser un PID
/// recycle revient a tuer un processus tiers choisi au hasard — ce que la liste
/// des processus proteges existe precisement pour empecher.
///
/// Toutes les dependances dangereuses sont injectees : aucun test ne tue jamais
/// de vrai processus.
public struct KillAction: Sendable {

    public enum Refus: Equatable, Sendable {
        /// Le nom relu ne correspond plus : le PID a ete reattribue.
        case pidRecycle
        /// Le processus n'existe plus du tout.
        case disparu
        /// Son arret casserait la session ou le systeme.
        case protege
        /// Il appartient a root ou a un autre utilisateur (spec 16.9).
        case nonPossede
        /// C'est nous.
        case soiMeme
    }

    public enum Resultat: Equatable, Sendable {
        case arrete(force: Bool)
        case refuse(Refus)
    }

    private let nomDuProcessus: @Sendable (Int32) -> String?
    private let envoyerSignal: @Sendable (Int32, Int32) -> Void
    private let estVivant: @Sendable (Int32) -> Bool
    private let pidCourant: Int32
    private let delaiAvantKill: TimeInterval

    public init(nomDuProcessus: @escaping @Sendable (Int32) -> String?,
                envoyerSignal: @escaping @Sendable (Int32, Int32) -> Void,
                estVivant: @escaping @Sendable (Int32) -> Bool,
                pidCourant: Int32 = ProcessInfo.processInfo.processIdentifier,
                delaiAvantKill: TimeInterval = 3) {
        self.nomDuProcessus = nomDuProcessus
        self.envoyerSignal = envoyerSignal
        self.estVivant = estVivant
        self.pidCourant = pidCourant
        self.delaiAvantKill = delaiAvantKill
    }

    public func arreter(_ cible: ProcessSample) -> Resultat {
        // Le recyclage se verifie EN PREMIER : c'est le seul refus dont
        // l'ignorance ferait tuer un processus tiers. Les autres protegent la
        // cible affichee, celui-ci protege un inconnu.
        guard let nomActuel = nomDuProcessus(cible.pid) else {
            return .refuse(.disparu)
        }
        guard nomActuel == cible.name else { return .refuse(.pidRecycle) }

        if cible.pid == pidCourant { return .refuse(.soiMeme) }
        if Scoring.isProtected(name: cible.name, pid: cible.pid) || cible.isProtected {
            return .refuse(.protege)
        }
        if !cible.isOwned { return .refuse(.nonPossede) }

        envoyerSignal(cible.pid, SIGTERM)
        if delaiAvantKill > 0 { Thread.sleep(forTimeInterval: delaiAvantKill) }
        guard estVivant(cible.pid) else { return .arrete(force: false) }

        // Un processus qui ignore SIGTERM est exactement celui qu'on veut
        // arreter — une boucle de crash ne cooperer pas. SIGKILL ne peut etre
        // ni ignore ni differe.
        envoyerSignal(cible.pid, SIGKILL)
        return .arrete(force: true)
    }

    /// Instance reelle, la seule qui touche au systeme.
    public static func reelle() -> KillAction {
        KillAction(
            nomDuProcessus: { pid in
                // Relecture bornee : un `ps` coince ne doit pas figer un clic.
                guard let data = GuardedProcess.run(
                        executable: "/bin/ps",
                        arguments: ["-p", String(pid), "-o", "comm="],
                        softTimeout: 2, hardTimeout: 3),
                      let texte = String(data: data, encoding: .utf8)
                else { return nil }
                let chemin = texte.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !chemin.isEmpty else { return nil }
                return String(chemin.split(separator: "/").last ?? "")
            },
            envoyerSignal: { pid, sig in _ = kill(pid, sig) },
            estVivant: { pid in kill(pid, 0) == 0 })
    }
}
