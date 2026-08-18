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

        init(pid: pid_t) { self.pid = pid }

        func send(_ signal: Int32) {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return }
            kill(pid, signal)
        }

        /// Apres cet appel, plus aucun signal ne peut partir.
        func close() {
            lock.lock()
            closed = true
            lock.unlock()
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
}
