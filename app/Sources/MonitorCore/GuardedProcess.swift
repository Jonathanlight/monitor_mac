import Darwin
import Foundation

/// Lancement de sous-processus avec une borne dure sur la duree.
///
/// Trois lecteurs de ce moteur passent par un sous-processus (`ps`,
/// `pmset -g therm`, `system_profiler`). Aucun n'a de raison de bloquer, et
/// tous peuvent le faire : un verrou sur la table des processus, un montage
/// reseau mort dans un chemin d'executable, un daemon qui ne repond pas. Sans
/// borne, un seul de ces cas fige l'instantane pour toujours — et `ps` tourne a
/// chaque echantillon, pas une fois par session.
///
/// `SIGTERM` seul ne suffit pas : un processus qui l'ignore
/// (`signal(SIGTERM, SIG_IGN)`) ne sort jamais. D'ou l'escalade en deux temps,
/// `SIGTERM` puis `SIGKILL`, ce dernier ne pouvant etre ni ignore ni differe.
///
/// Envoyer un signal a un PID est dangereux des lors que le noyau peut le
/// reattribuer : viser un PID recycle revient a tuer un processus tiers, ce que
/// la liste des processus proteges existe precisement pour empecher. Deux
/// precautions ici :
///
/// - le PID est capture dans une locale **avant** que les taches differees ne
///   soient planifiees ; elles ne lisent jamais l'objet `Process`, dont
///   Foundation mute l'etat depuis son propre fil ;
/// - un verrou (`SignalGate`) rend le signal et la moisson mutuellement
///   exclusifs : des que `waitUntilExit()` a rendu la main, plus aucun signal
///   ne part, meme si la tache differee a demarre entre-temps — `cancel()`
///   n'arrete pas un `DispatchWorkItem` deja commence.
///
/// Il subsiste une fenetre que l'API `Process` ne permet pas de fermer : entre
/// l'instant ou Foundation moissonne l'enfant sur son fil interne et l'instant
/// ou `waitUntilExit()` rend la main ici, le PID est deja libre. La refermer
/// completement demanderait de posseder l'appel `waitpid`, donc de remplacer
/// `Process` par `posix_spawn`. Le choix fait ici est de reduire la fenetre a
/// quelques microsecondes plutot que de reecrire le lancement de processus.
public enum GuardedProcess {

    private final class SignalGate: @unchecked Sendable {
        private let lock = NSLock()
        private let pid: pid_t
        private var closed = false
        private var envoye = false

        init(pid: pid_t) { self.pid = pid }

        func send(_ signal: Int32) {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return }
            envoye = true
            kill(pid, signal)
        }

        /// Vrai des qu'un signal a reellement ete envoye (donc que la borne
        /// soft ou hard s'est declenchee), independamment de `close()`.
        var aEnvoyeUnSignal: Bool {
            lock.lock(); defer { lock.unlock() }; return envoye
        }

        /// Apres cet appel, plus aucun signal ne peut partir.
        func close() {
            lock.lock()
            closed = true
            lock.unlock()
        }
    }

    /// Boite verrouillee pour la sortie d'erreur lue sur un autre fil : la
    /// meme raison que `SignalGate`, Swift 6 en concurrence stricte refusant
    /// qu'une fermeture `@Sendable` capture une variable mutable nue.
    private final class TamponErreur: @unchecked Sendable {
        private let verrou = NSLock()
        private var donnees = Data()

        func remplir(_ nouvelles: Data) {
            verrou.lock(); donnees = nouvelles; verrou.unlock()
        }
        var contenu: Data {
            verrou.lock(); defer { verrou.unlock() }; return donnees
        }
    }

    /// Execute une commande et rend sa sortie standard.
    ///
    /// - Returns: la sortie standard si le processus s'est termine de lui-meme
    ///   avec un statut nul dans les temps ; `nil` dans tous les autres cas
    ///   (lancement impossible, delai depasse, statut non nul, mort par
    ///   signal). Un `nil` est une mesure absente, jamais une mesure a zero.
    public static func run(executable: String,
                    arguments: [String],
                    softTimeout: TimeInterval,
                    hardTimeout: TimeInterval) -> Data? {
        // Les fils de la concurrence Swift ne vident pas de reserve
        // d'autorelease : sans celle-ci, chaque `ps` ou `pmset` laissait ses
        // objets Foundation (Process, Pipe, FileHandle) vivre jusqu'a la fin
        // de l'app, soit environ 4 Mo de plus par minute.
        autoreleasepool {
            lancer(executable: executable, arguments: arguments,
                   softTimeout: softTimeout, hardTimeout: hardTimeout)
        }
    }

    private static func lancer(executable: String,
                               arguments: [String],
                               softTimeout: TimeInterval,
                               hardTimeout: TimeInterval) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }

        // Capture avant planification : les taches differees ne touchent plus
        // jamais a `p`.
        let gate = SignalGate(pid: p.processIdentifier)
        let sigterm = DispatchWorkItem { gate.send(SIGTERM) }
        let sigkill = DispatchWorkItem { gate.send(SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + softTimeout, execute: sigterm)
        DispatchQueue.global().asyncAfter(deadline: .now() + hardTimeout, execute: sigkill)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        gate.close()
        sigterm.cancel()
        sigkill.cancel()

        guard p.terminationReason == .exit, p.terminationStatus == 0 else { return nil }
        return data
    }

    /// Sortie detaillee d'un sous-processus : contrairement a `run`, ne
    /// remplace pas l'echec par un `nil` opaque. Un appelant qui doit
    /// distinguer *pourquoi* la commande n'a pas produit de resultat
    /// exploitable (annulation, delai depasse, statut non nul — le cas de
    /// `PrivilegedRunner`) a besoin de ces details ; `run` reste la version
    /// simple pour ceux qui n'en ont pas besoin.
    public struct SortieDetaillee: Sendable {
        public let donnees: Data
        public let erreur: Data
        /// Statut de sortie si le processus s'est termine de lui-meme ; -1
        /// s'il a ete tue par un signal non issu d'une sortie normale.
        public let statut: Int32
        /// Vrai des que la borne soft ou hard a du envoyer un signal. Un
        /// statut de sortie peut alors ne pas raconter la vraie histoire : le
        /// delai prime sur le statut.
        public let delaiDepasse: Bool

        public init(donnees: Data, erreur: Data, statut: Int32, delaiDepasse: Bool) {
            self.donnees = donnees
            self.erreur = erreur
            self.statut = statut
            self.delaiDepasse = delaiDepasse
        }
    }

    /// Comme `run`, mais remonte le statut de sortie et la sortie d'erreur au
    /// lieu de les effacer derriere un `nil` opaque.
    ///
    /// - Returns: `nil` seulement si le lancement lui-meme a echoue
    ///   (executable introuvable, permissions). Dans tous les autres cas —
    ///   statut non nul, mort par signal, delai depasse — une
    ///   `SortieDetaillee` est rendue, avec assez d'information pour que
    ///   l'appelant distingue ces cas plutot que de tout aplatir en un seul
    ///   echec.
    public static func runDetaille(executable: String,
                    arguments: [String],
                    softTimeout: TimeInterval,
                    hardTimeout: TimeInterval,
                    environment: [String: String]? = nil) -> SortieDetaillee? {
        // Meme reserve que `run`.
        autoreleasepool {
            lancerDetaille(executable: executable, arguments: arguments, softTimeout: softTimeout,
                           hardTimeout: hardTimeout, environment: environment)
        }
    }

    private static func lancerDetaille(executable: String,
                                       arguments: [String],
                                       softTimeout: TimeInterval,
                                       hardTimeout: TimeInterval,
                                       environment: [String: String]?) -> SortieDetaillee? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let environment { p.environment = environment }
        let pipeSortie = Pipe()
        let pipeErreur = Pipe()
        p.standardOutput = pipeSortie
        p.standardError = pipeErreur
        do { try p.run() } catch { return nil }

        let gate = SignalGate(pid: p.processIdentifier)
        let sigterm = DispatchWorkItem { gate.send(SIGTERM) }
        let sigkill = DispatchWorkItem { gate.send(SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + softTimeout, execute: sigterm)
        DispatchQueue.global().asyncAfter(deadline: .now() + hardTimeout, execute: sigkill)

        // Les deux tubes se drainent CONCURREMMENT. Les lire l'un apres
        // l'autre interbloque des que l'enfant ecrit plus qu'un tampon de tube
        // (64 Ko) sur celui qu'on ne lit pas encore : l'enfant bloque en
        // ecriture sur `stderr`, le parent bloque en lecture sur `stdout`, et
        // seule la borne dure defait la situation — en tuant un enfant qui se
        // portait bien et en perdant sa sortie. `purge` n'ecrit rien de tel,
        // mais cette methode est publique (Ruling 35).
        let boite = TamponErreur()
        let attente = DispatchGroup()
        DispatchQueue.global().async(group: attente) {
            boite.remplir(pipeErreur.fileHandleForReading.readDataToEndOfFile())
        }
        let donnees = pipeSortie.fileHandleForReading.readDataToEndOfFile()
        attente.wait()
        let erreur = boite.contenu
        p.waitUntilExit()
        gate.close()
        sigterm.cancel()
        sigkill.cancel()

        let statut = p.terminationReason == .exit ? p.terminationStatus : -1
        return SortieDetaillee(donnees: donnees, erreur: erreur, statut: statut,
                               delaiDepasse: gate.aEnvoyeUnSignal)
    }
}
