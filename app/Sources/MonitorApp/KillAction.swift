import Darwin
import Foundation
import MonitorCore

/// Arrete un processus, et refuse de le faire pour six raisons differentes
/// avant d'envoyer le moindre signal.
///
/// Les refus sont l'essentiel de ce composant. Un `kill` est irreversible, et
/// la liste sur laquelle l'utilisateur clique a ete mesuree quelques secondes
/// plus tot : entre les deux, le noyau a pu reattribuer le PID. Viser un PID
/// recycle revient a tuer un processus tiers choisi au hasard — ce que la
/// liste des processus proteges existe precisement pour empecher.
///
/// L'identite de la cible (nom, et date de lancement quand elle est connue)
/// est reverifiee deux fois : juste avant `SIGTERM`, et de nouveau juste
/// avant `SIGKILL` (ronde de correction 1, Ruling 18). La seconde
/// reverification existe parce que c'est NOTRE `SIGTERM` qui libere le PID
/// si la cible obtempere : si le noyau le reattribue pendant les secondes
/// d'attente, `SIGKILL` — ni ignorable ni differable, sans aucun nettoyage —
/// partirait vers un inconnu si rien ne le retenait.
///
/// Meme avec ces deux reverifications, une fenetre subsiste : entre le
/// dernier controle d'identite fait ici et l'appel a `kill(2)` qui suit
/// immediatement, le noyau peut encore reattribuer le PID. `kill(2)` ne
/// prend qu'un entier ; il n'existe pas d'appel « verifier-puis-signaler »
/// atomique dans l'API POSIX, pas plus qu'il n'en existe pour `waitpid`
/// (voir `GuardedProcess`, qui documente la meme fenetre pour la moisson
/// d'un sous-processus). Cette fenetre-la se compte en microsecondes — le
/// temps d'un retour de fonction — et ne se ferme pas sans un mecanisme que
/// macOS n'expose pas a un processus non privilegie. Les deux
/// reverifications ne l'eliminent pas ; elles la reduisent de plusieurs
/// secondes a quelques microsecondes.
///
/// Toutes les dependances dangereuses sont injectees : aucun test ne tue
/// jamais de vrai processus.
public struct KillAction: Sendable {

    public enum Refus: Equatable, Sendable {
        /// Le nom (ou la date de lancement) relu ne correspond plus : le PID
        /// a ete reattribue.
        case pidRecycle
        /// Le processus n'existe plus du tout.
        case disparu
        /// Le nom n'a pas pu etre relu (ex. `ps` sature par une machine en
        /// detresse) alors que le processus est toujours vivant : on ne peut
        /// pas dire si c'est encore la cible affichee ou un inconnu qui a
        /// recycle son PID. Trop dangereux pour signaler quoi que ce soit.
        case verificationImpossible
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

    /// Etat d'identite d'un PID au moment du controle : le meme calcul sert
    /// avant `SIGTERM` et avant `SIGKILL` (voir la documentation de tete).
    private enum Identite {
        case confirmee
        case recyclee
        case disparu
        case verificationImpossible
    }

    private let nomDuProcessus: @Sendable (Int32) -> String?
    private let dateDeLancement: @Sendable (Int32) -> Date?
    private let envoyerSignal: @Sendable (Int32, Int32) -> Bool
    private let estVivant: @Sendable (Int32) -> Bool
    private let pidCourant: Int32
    private let delaiAvantKill: TimeInterval

    public init(nomDuProcessus: @escaping @Sendable (Int32) -> String?,
                dateDeLancement: @escaping @Sendable (Int32) -> Date?,
                envoyerSignal: @escaping @Sendable (Int32, Int32) -> Bool,
                estVivant: @escaping @Sendable (Int32) -> Bool,
                pidCourant: Int32 = ProcessInfo.processInfo.processIdentifier,
                delaiAvantKill: TimeInterval = 3) {
        self.nomDuProcessus = nomDuProcessus
        self.dateDeLancement = dateDeLancement
        self.envoyerSignal = envoyerSignal
        self.estVivant = estVivant
        self.pidCourant = pidCourant
        self.delaiAvantKill = delaiAvantKill
    }

    /// Verifie que le PID designe toujours la cible affichee.
    ///
    /// Deux gardes, comme `ProcessSampler.computePercent` : le nom d'abord
    /// (un homonyme est le cas courant avec des processus auxiliaires
    /// relances en boucle, pas une exception), la date de lancement ensuite
    /// quand elle est connue des deux cotes. Si l'une des deux dates manque,
    /// on se rabat sur le nom seul plutot que de refuser par prudence
    /// excessive — c'etait deja tout ce dont on disposait avant Ruling 20.
    private func identite(de cible: ProcessSample) -> Identite {
        guard let nomActuel = nomDuProcessus(cible.pid) else {
            // Le nom n'a pas pu etre relu : ca ne veut pas dire que le
            // processus a disparu. Un `ps` qui depasse sa borne sur une
            // machine saturee — celle que cet outil existe pour observer —
            // rend aussi `nil`. `estVivant`, qui ne fork jamais, tranche.
            return estVivant(cible.pid) ? .verificationImpossible : .disparu
        }
        guard nomActuel == cible.name else { return .recyclee }
        if let dateCible = cible.startedAt,
           let dateActuelle = dateDeLancement(cible.pid),
           dateActuelle != dateCible {
            return .recyclee
        }
        return .confirmee
    }

    /// Bloque le fil appelant jusqu'a `delaiAvantKill` (3 s par defaut dans
    /// l'usage reel, 0 dans les tests) : a n'appeler jamais depuis le fil
    /// principal, sous peine de figer l'interface pendant l'attente entre
    /// `SIGTERM` et une eventuelle escalade `SIGKILL`.
    public func arreter(_ cible: ProcessSample) -> Resultat {
        // L'identite se verifie EN PREMIER, avant tout autre refus : c'est
        // le seul controle dont l'ignorance ferait agir sur un processus
        // tiers plutot que de simplement laisser la cible affichee tranquille
        // — les refus qui suivent (protege, non possede, soi-meme) protegent
        // tous la cible elle-meme, jamais un inconnu.
        switch identite(de: cible) {
        case .disparu: return .refuse(.disparu)
        case .verificationImpossible: return .refuse(.verificationImpossible)
        case .recyclee: return .refuse(.pidRecycle)
        case .confirmee: break
        }

        if cible.pid == pidCourant { return .refuse(.soiMeme) }
        if Scoring.isProtected(name: cible.name, pid: cible.pid) || cible.isProtected {
            return .refuse(.protege)
        }
        if !cible.isOwned { return .refuse(.nonPossede) }

        guard envoyerSignal(cible.pid, SIGTERM) else {
            // `kill` a echoue au moment meme de l'envoi (typiquement ESRCH) :
            // la cible etait deja morte pour une raison qui ne nous
            // appartient pas. Rien a attendre, rien a forcer.
            return .arrete(force: false)
        }
        if delaiAvantKill > 0 { Thread.sleep(forTimeInterval: delaiAvantKill) }
        guard estVivant(cible.pid) else { return .arrete(force: false) }

        // Reverification avant `SIGKILL` (Ruling 18) : notre `SIGTERM` peut
        // avoir libere ce PID pendant l'attente. Toute reponse autre que
        // "toujours la meme cible" annule l'escalade — y compris
        // `.verificationImpossible`, ou l'on ne sait plus si on parle encore
        // a la cible d'origine. `SIGKILL` ne pouvant etre ni ignore ni
        // differe, il n'y a pas de seconde chance si on se trompe ici.
        guard case .confirmee = identite(de: cible) else {
            return .arrete(force: false)
        }

        // Un processus qui ignore SIGTERM est exactement celui qu'on veut
        // arreter — une boucle de crash ne cooperer pas. SIGKILL ne peut etre
        // ni ignore ni differe.
        _ = envoyerSignal(cible.pid, SIGKILL)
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
                // Normalisation partagee avec `ProcessSampler.parse` : deux
                // implementations independantes de la meme regle avaient des
                // replis divergents (ronde de correction 1, Ruling 21).
                return ProcessSampler.normalizedName(from: chemin)
            },
            dateDeLancement: { pid in
                // sysctl, en processus, sans fork : pas de sous-processus
                // supplementaire a attendre pour cette seconde garde.
                ProcessSampler.startTimes()[pid]
            },
            envoyerSignal: { pid, sig in kill(pid, sig) == 0 },
            estVivant: { pid in kill(pid, 0) == 0 })
    }
}
