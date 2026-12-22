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
    private let porte = NSCondition()

    var reponses: [OutilCommande: SortieOutil] {
        get { verrou.lock(); defer { verrou.unlock() }; return _reponses }
        set { verrou.lock(); defer { verrou.unlock() }; _reponses = newValue }
    }
    /// Ecriture atomique d'une reponse.
    func repondre(_ commande: OutilCommande, _ sortie: SortieOutil) {
        verrou.lock(); defer { verrou.unlock() }
        _reponses[commande] = sortie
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

    /// Les prochains `executer` attendent `liberer()` (au plus 5 s, pour ne
    /// jamais laisser un fil bloque si un test echoue avant de liberer).
    func bloquer() {
        porte.lock(); _bloque = true; porte.unlock()
    }
    func liberer() {
        porte.lock(); _bloque = false; porte.broadcast(); porte.unlock()
    }

    func executer(_ commande: OutilCommande) -> SortieOutil? {
        verrou.lock()
        _recues.append(commande)
        verrou.unlock()
        let echeance = Date().addingTimeInterval(5)
        porte.lock()
        while _bloque && porte.wait(until: echeance) {}
        porte.unlock()
        avantRetour?()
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

/// Variante asynchrone de `sonder` pour un etat @MainActor : verifie, puis
/// cede le fil principal 10 ms, jusqu'a la condition ou l'echeance.
@MainActor
func sonderAsync(delai: TimeInterval = 2, _ condition: @MainActor () -> Bool) async -> Bool {
    let limite = Date().addingTimeInterval(delai)
    while Date() < limite {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
