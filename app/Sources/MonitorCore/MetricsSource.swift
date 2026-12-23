import Foundation

/// Ce que l'interface connait du monde. Elle ignore si les chiffres viennent
/// d'un appel systeme, d'un sous-processus ou d'un fichier de test : c'est la
/// seule raison pour laquelle le moteur a pu changer entre deux etapes sans
/// qu'une ligne de vue soit reecrite.
///
/// Deux verbes separes, et non un seul parametre par drapeau (ronde de
/// correction de la tache 4) : les jauges coutent ~100 ms, `ps` de 250 ms a
/// 1,5 s (spec 16.3), et les deux cadences tournent sur des fils distincts
/// qui se recouvrent des que la machine souffre. Un seul `snapshot` partage
/// entre les deux fils forcerait un conformant a proteger un etat interne
/// (delta CPU, cache de processus) contre des appels concurrents portant des
/// intentions differentes — la source de deux defauts reels dans la version
/// a un seul verbe : une course sur le cache de processus (sur-liberation
/// possible d'un tableau Swift lu et ecrit en meme temps, donc crash), et un
/// delta CPU calcule sur quelques millisecondes quand les deux cadences se
/// rejoignent, rendant un `CPUSample` a zero — une mesure absente deguisee en
/// machine parfaitement calme.
public protocol MetricsSource: Sendable {
    /// Instantane complet : jauges, diagnostics, verdict. Reutilise toujours
    /// la derniere liste de processus posee par `refreshProcesses()` — cette
    /// methode ne relance jamais `ps` elle-meme, et reste seule proprietaire
    /// de toute reference necessaire au calcul d'un taux (le delta CPU
    /// notamment).
    func snapshot() throws -> Snapshot

    /// Relance la collecte des processus et met a jour le cache que lira le
    /// prochain `snapshot()`. Ne rend rien : c'est a l'appelant de decider ce
    /// qu'il publie, et quand.
    func refreshProcesses() throws

    /// Abandonne la liste de processus et sa reference de taux : le prochain
    /// `snapshot()` n'en a plus, et le prochain `refreshProcesses()` repart
    /// d'un amorcage. Appele par l'horloge des processus quand elle cesse de
    /// relever (mode leger) : une liste qui vieillit des heures ne doit ni
    /// designer de coupable, ni servir de reference a un taux.
    func oublierProcessus()
}

extension MetricsSource {
    /// Rien a oublier pour une source sans cache de processus.
    public func oublierProcessus() {}
}
