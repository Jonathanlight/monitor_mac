import XCTest
@testable import MonitorCore

/// La garde de duree n'avait aucun test, alors que trois lecteurs du moteur en
/// dependent (`ps`, `pmset -g therm`, `system_profiler`) et que `ps` est
/// desormais rappele toutes les 2 a 15 secondes pendant des heures.
final class GuardedProcessTests: XCTestCase {

    // Un processus qui ignore SIGTERM ne sort jamais de lui-meme : c'est le cas
    // que la borne dure existe pour couvrir. Sans SIGKILL, l'appelant attend
    // indefiniment — un fil du pool cooperatif perdu pour la duree du
    // programme.
    ///
    /// La boucle occupee plutot qu'un `sleep` : `sh -c "trap '' TERM; sleep 30"`
    /// lancerait un petit-fils qui herite du tuyau, et `readDataToEndOfFile()`
    /// attendrait la fermeture de SON extremite d'ecriture bien apres la mort
    /// du fils. La garde ne borne que ce qu'elle a lance ; le cas du petit-fils
    /// est verse au rapport de revue.
    func testUnProcessusQuiIgnoreSigtermEstQuandMemeTue() {
        let debut = Date()
        let sortie = GuardedProcess.run(
            executable: "/bin/sh",
            arguments: ["-c", "trap '' TERM; while :; do :; done"],
            softTimeout: 0.2, hardTimeout: 0.4)
        let cout = Date().timeIntervalSince(debut)

        XCTAssertNil(sortie, "un processus tue par signal ne rend pas de mesure")
        XCTAssertLessThan(cout, 5.0,
                          "la borne dure n'a pas ete appliquee : \(cout) s")
    }

    // Le cas nominal : une commande qui repond dans les temps rend bien sa
    // sortie standard, sinon la garde ferait disparaitre les mesures qu'elle
    // est censee proteger.
    func testUneCommandeRapideRendSaSortie() throws {
        let data = try XCTUnwrap(GuardedProcess.run(
            executable: "/bin/echo", arguments: ["bonjour"],
            softTimeout: 5, hardTimeout: 6))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "bonjour\n")
    }

    // Un statut non nul est une absence de mesure, pas une mesure vide : une
    // sortie partielle interpretee comme une liste de processus vide se lirait
    // comme une machine sans aucun processus.
    func testUnStatutNonNulNeRendRien() {
        XCTAssertNil(GuardedProcess.run(executable: "/bin/sh",
                                        arguments: ["-c", "echo partiel; exit 3"],
                                        softTimeout: 5, hardTimeout: 6))
    }

    // runDetaille existe pour les appelants (PrivilegedRunner) qui doivent
    // distinguer *pourquoi* une commande n'a rien rendu d'exploitable :
    // contrairement a run, elle ne remplace jamais l'echec par un nil opaque
    // tant que le lancement a reussi.
    func testRunDetailleRendLeStatutEtLaSortieDErreur() throws {
        let sortie = try XCTUnwrap(GuardedProcess.runDetaille(
            executable: "/bin/sh",
            arguments: ["-c", "echo dehors; echo dedans 1>&2; exit 7"],
            softTimeout: 5, hardTimeout: 6))
        XCTAssertEqual(String(decoding: sortie.donnees, as: UTF8.self), "dehors\n")
        XCTAssertEqual(String(decoding: sortie.erreur, as: UTF8.self), "dedans\n")
        XCTAssertEqual(sortie.statut, 7)
        XCTAssertFalse(sortie.delaiDepasse)
    }

    // Le meme cas que testUnProcessusQuiIgnoreSigtermEstQuandMemeTue, mais
    // pour la variante detaillee : le delai doit se voir dans le resultat au
    // lieu de disparaitre derriere un nil qui ne distinguerait pas ce cas
    // d'un simple statut non nul.
    func testRunDetailleSignaleLeDelaiDepasse() throws {
        let debut = Date()
        let sortie = try XCTUnwrap(GuardedProcess.runDetaille(
            executable: "/bin/sh",
            arguments: ["-c", "trap '' TERM; while :; do :; done"],
            softTimeout: 0.2, hardTimeout: 0.4))
        let cout = Date().timeIntervalSince(debut)

        XCTAssertTrue(sortie.delaiDepasse)
        XCTAssertLessThan(cout, 5.0,
                          "la borne dure n'a pas ete appliquee : \(cout) s")
    }

    // Drainer `stdout` jusqu'a EOF PUIS `stderr` interbloque des que l'enfant
    // ecrit plus qu'un tampon de tube (64 Ko) sur `stderr` avant de fermer
    // `stdout` : personne ne lit `stderr`, l'enfant bloque en ecriture, le
    // parent bloque en lecture de `stdout`, et seule la borne dure defait la
    // situation — la sortie est alors perdue et `delaiDepasse` accuse a tort
    // un enfant qui se portait bien. Inatteignable avec `purge`, mais
    // `runDetaille` est publique (Ruling 35).
    func testRunDetailleNInterbloquePasSurUneGrosseSortieDErreur() throws {
        let debut = Date()
        let sortie = try XCTUnwrap(GuardedProcess.runDetaille(
            executable: "/bin/sh",
            // 200 Ko sur stderr avant le premier octet de stdout.
            arguments: ["-c", "i=0; while [ $i -lt 200 ]; do "
                            + "printf '%01024d' $i 1>&2; i=$((i+1)); done; echo fini"],
            // Bornes larges a dessein : sur une machine bridee a 20 % — l'etat
            // ordinaire de celle-ci sur batterie — 200 tours de coquille
            // peuvent depasser une borne souple serree, et le test accuserait
            // un interblocage la ou il n'y a qu'une machine lente. Sans
            // correction l'enfant bloque pour toujours : c'est la borne qui le
            // libere, a 30 s, tres au-dela du seuil verifie plus bas.
            softTimeout: 30, hardTimeout: 32))
        let cout = Date().timeIntervalSince(debut)

        XCTAssertEqual(String(decoding: sortie.donnees, as: UTF8.self), "fini\n")
        XCTAssertEqual(sortie.erreur.count, 200 * 1024)
        XCTAssertEqual(sortie.statut, 0)
        XCTAssertFalse(sortie.delaiDepasse,
                       "l'enfant a ete tue par la borne alors qu'il n'a jamais bloque")
        XCTAssertLessThan(cout, 10.0, "lecture sequentielle des deux tubes : \(cout) s")
    }
}
