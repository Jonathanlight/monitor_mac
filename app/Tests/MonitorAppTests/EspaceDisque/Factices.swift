import Foundation
import XCTest
@testable import MonitorApp

/// Executeur d'outils pour les tests : jamais de vrai processus. Les reponses
/// sont indexees par commande ; une commande sans reponse rend nil (introuvable).
final class ExecuteurOutilFactice: ExecuteurOutil, @unchecked Sendable {
    private let verrou = NSLock()
    private var _reponses: [OutilCommande: SortieOutil] = [:]
    private var _installes: Set<String>? = nil
    private var _recues: [OutilCommande] = []
    private var _avantRetour: (() -> Void)?
    private var _bloque = false
    private let barriere = DispatchSemaphore(value: 0)

    var reponses: [OutilCommande: SortieOutil] {
        get { verrou.lock(); defer { verrou.unlock() }; return _reponses }
        set { verrou.lock(); defer { verrou.unlock() }; _reponses = newValue }
    }
    /// Par defaut tous les executables sont installes.
    var installes: Set<String> {
        get { verrou.lock(); defer { verrou.unlock() }; return _installes ?? Set(OutilCommande.allCases.map(\.executable)) }
        set { verrou.lock(); defer { verrou.unlock() }; _installes = newValue }
    }
    var recues: [OutilCommande] {
        verrou.lock(); defer { verrou.unlock() }; return _recues
    }
    var avantRetour: (() -> Void)? {
        get { verrou.lock(); defer { verrou.unlock() }; return _avantRetour }
        set { verrou.lock(); defer { verrou.unlock() }; _avantRetour = newValue }
    }

    /// Les prochains `executer` attendent `liberer()`.
    func bloquer() {
        verrou.lock(); _bloque = true; verrou.unlock()
    }
    func liberer() {
        verrou.lock(); let etait = _bloque; _bloque = false; verrou.unlock()
        if etait { barriere.signal() }
    }

    func executer(_ commande: OutilCommande) -> SortieOutil? {
        verrou.lock()
        _recues.append(commande)
        let doitAttendre = _bloque
        verrou.unlock()
        if doitAttendre {
            barriere.wait()
            // Un seul appel bloque est libere par liberer(); on rend le signal
            // pour que d'autres appels bloques en attente passent aussi.
            barriere.signal()
        }
        let avant = avantRetour
        avant?()
        return reponses[commande]
    }

    func estInstalle(_ executable: String) -> Bool {
        installes.contains(executable)
    }
}

/// Attend une condition par sondage borne, sans `sleep` suivi d'une assertion.
/// Rend true des que la condition est vraie, false si le delai est ecoule.
func sonder(delai: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let limite = Date().addingTimeInterval(delai)
    while Date() < limite {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    return condition()
}
