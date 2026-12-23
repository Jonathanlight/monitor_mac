import Darwin
import Foundation
import MonitorCore

/// Arrete un processus, et refuse de le faire pour sept raisons differentes.
///
/// Six tombent avant le moindre signal : PID recycle, processus disparu,
/// verification impossible, processus protege, nous-memes, et processus qui ne
/// nous appartient pas (`isOwned` faux). C'est le chemin normal, et sur ces
/// six-la rien n'a ete envoye a personne.
///
/// Les deux autres situations vivent apres une tentative d'envoi, et ce que le
/// refus signifie alors n'est plus le meme :
/// - `.refuseParLeNoyau` traduit un `EPERM` rendu par `kill(2)`, sur `SIGTERM`
///   comme sur `SIGKILL` : la cible est vivante et hors de portee. Ce cas est
///   distinct de `.nonPossede` — `isOwned` a deja ete verifie vrai — parce que
///   sa cause probable est un PID reattribue, et que les deux ne demandent pas
///   la meme chose a l'utilisateur (voir la documentation des deux cas).
/// - `.verificationImpossible` traduit soit un echec de `kill(2)` que rien ne
///   permet d'interpreter, soit une identite redevenue inverifiable a la
///   reverification d'avant `SIGKILL` ; ce refus a donc aussi un chemin
///   pre-signal, contrairement au precedent.
///
/// Sur le chemin `SIGKILL` de ces deux refus, notre `SIGTERM` est deja parti et
/// a pu faire son effet : leurs messages ne revendiquent aucune issue. Ils
/// disent « je ne peux pas affirmer ce qui s'est passe », jamais « rien ne
/// s'est passe ».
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
/// Toute incertitude rencontree en cours de route — nom illisible, date de
/// lancement illisible, `kill` qui echoue pour une raison qu'on ne peut pas
/// interpreter — se rend en `.refuse(.verificationImpossible)`, jamais en
/// `.arrete` (ronde de correction 2). Un arret annonce a tort est pire qu'un
/// refus a tort : le premier fait croire qu'une boucle de crash est
/// maitrisee alors qu'elle tourne toujours.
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
        /// Une verification necessaire (nom, date de lancement, ou l'envoi
        /// du signal lui-meme) a echoue pour une raison qu'on ne peut pas
        /// interpreter comme "vivant et identifie" ni comme "mort" — ex.
        /// `ps` sature par une machine en detresse, `sysctl` en echec, ou un
        /// `kill` qui rend une erreur inattendue. Trop dangereux pour
        /// annoncer quoi que ce soit d'autre.
        case verificationImpossible
        /// Son arret casserait la session ou le systeme.
        case protege
        /// Il appartient a root ou a un autre utilisateur (spec 16.9).
        ///
        /// Ne sort que du controle `isOwned`, avant tout signal, sur une
        /// identite verifiee quelques microsecondes plus tot : la cible EST
        /// celle qui est affichee, et elle appartient a quelqu'un d'autre.
        /// C'est ce qui autorise son message a nommer `sudo kill <pid>` — le
        /// seul recours utile, sans quoi l'utilisateur reste devant une boucle
        /// de crash qu'il voit et ne peut pas arreter.
        case nonPossede
        /// `kill(2)` a rendu `EPERM` : c'est le NOYAU qui refuse le signal,
        /// pas nous.
        ///
        /// Distinct de `.nonPossede` (revue finale de branche) parce que les
        /// deux ne demandent pas la meme chose a l'utilisateur. La cause
        /// probable est ici celle que documente la tete de ce fichier : le PID
        /// a ete reattribue a un processus root dans la fenetre residuelle.
        /// Conseiller `sudo kill` sur ce PID reviendrait a conseiller
        /// d'elever les privileges pour reussir a la main exactement ce que ce
        /// refus vient d'empecher — alors que tout ce composant existe pour ne
        /// pas frapper un PID recycle. La seule chose a faire d'abord est de
        /// verifier a qui appartient ce PID.
        case refuseParLeNoyau
        /// C'est nous.
        case soiMeme
    }

    public enum Resultat: Equatable, Sendable {
        case arrete(force: Bool)
        case refuse(Refus)
    }

    /// Issue d'une tentative d'envoi de signal, distinguee par `errno`
    /// (ronde de correction 2, Ruling B) : un retour non nul de `kill` ne
    /// veut pas toujours dire "la cible est deja partie". `EPERM` veut dire
    /// le contraire — la cible est vivante, mais nous n'avons pas le droit
    /// de la toucher, typiquement parce que le PID a ete reattribue a un
    /// processus root dans la fenetre residuelle documentee plus haut.
    public enum EnvoiSignal: Equatable, Sendable {
        /// `kill` a rendu zero : le signal est parti.
        case envoye
        /// `ESRCH` : aucun processus a ce PID. La cible est deja partie,
        /// pour une raison qui ne nous appartient pas forcement.
        case cibleAbsente
        /// `EPERM` : un processus existe a ce PID mais nous n'avons pas le
        /// droit de lui envoyer de signal.
        case nonAutorise
        /// Toute autre erreur : ni confirmee morte, ni confirmee vivante et
        /// hors de portee. On ne sait pas ce qui s'est passe.
        case echecInconnu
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
    private let envoyerSignal: @Sendable (Int32, Int32) -> EnvoiSignal
    private let estVivant: @Sendable (Int32) -> Bool
    private let pidCourant: Int32
    private let delaiAvantKill: TimeInterval

    public init(nomDuProcessus: @escaping @Sendable (Int32) -> String?,
                dateDeLancement: @escaping @Sendable (Int32) -> Date?,
                envoyerSignal: @escaping @Sendable (Int32, Int32) -> EnvoiSignal,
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
    /// quand elle est connue du cote de la cible affichee.
    ///
    /// `cible.startedAt == nil` (jamais capturee — ancien document, ou
    /// `sysctl` avait deja echoue au moment du releve `ps`) : repli
    /// defendable sur le nom seul, exactement ce dont on disposait avant
    /// Ruling 20. Mais si `cible.startedAt` EST connue et que la relecture
    /// actuelle echoue, on ne confirme pas une identite qu'on n'a pas pu
    /// verifier (ronde de correction 2, Ruling C) : une date illisible n'est
    /// pas une date qui correspond.
    private func identite(de cible: ProcessSample) -> Identite {
        guard let nomActuel = nomDuProcessus(cible.pid) else {
            // Le nom n'a pas pu etre relu : ca ne veut pas dire que le
            // processus a disparu. Un `ps` qui depasse sa borne sur une
            // machine saturee — celle que cet outil existe pour observer —
            // rend aussi `nil`. `estVivant`, qui ne fork jamais, tranche.
            return estVivant(cible.pid) ? .verificationImpossible : .disparu
        }
        guard nomActuel == cible.name else { return .recyclee }

        if let dateCible = cible.startedAt {
            guard let dateActuelle = dateDeLancement(cible.pid) else {
                return .verificationImpossible
            }
            guard dateActuelle == dateCible else { return .recyclee }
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

        // Protege (2) avant soi-meme (3) : l'ordre est celui de la spec 16.5.
        // Le cas ou les deux s'appliquent n'existe pas aujourd'hui — notre
        // propre nom n'est pas dans la liste protegee — mais l'ordre inverse
        // n'a jamais ete decide par personne (Ruling 35).
        if Scoring.isProtected(name: cible.name, pid: cible.pid) || cible.isProtected {
            return .refuse(.protege)
        }
        if cible.pid == pidCourant { return .refuse(.soiMeme) }
        if !cible.isOwned { return .refuse(.nonPossede) }

        switch envoyerSignal(cible.pid, SIGTERM) {
        case .envoye:
            break
        case .cibleAbsente:
            // La cible etait deja morte au moment meme de l'envoi, pour une
            // raison qui ne nous appartient pas. Rien a attendre, rien a
            // forcer.
            return .arrete(force: false)
        case .nonAutorise:
            // La cible est vivante mais nous n'avons pas le droit de la
            // toucher : le PID a pu etre reattribue a un processus root
            // dans la fenetre residuelle documentee plus haut, ou la cible
            // est setuid. Ce n'est pas un arret — et ce n'est pas
            // `.nonPossede` : `isOwned` vient d'etre verifie vrai deux lignes
            // plus haut, donc ce refus-ci ne parle pas de propriete mais du
            // noyau qui dit non, avec un PID dont l'identite est desormais
            // suspecte.
            return .refuse(.refuseParLeNoyau)
        case .echecInconnu:
            return .refuse(.verificationImpossible)
        }

        if delaiAvantKill > 0 { Thread.sleep(forTimeInterval: delaiAvantKill) }
        guard estVivant(cible.pid) else { return .arrete(force: false) }

        // Reverification avant `SIGKILL` (Ruling 18) : notre `SIGTERM` peut
        // avoir libere ce PID pendant l'attente. `SIGKILL` ne pouvant etre
        // ni ignore ni differe, il n'y a pas de seconde chance si on se
        // trompe ici.
        switch identite(de: cible) {
        case .confirmee:
            break
        case .verificationImpossible:
            // On vient d'etablir que QUELQUE CHOSE tourne sous ce PID
            // (`estVivant` ci-dessus), mais on ne peut plus dire si c'est
            // encore la cible d'origine. Annoncer un arret ici mentirait
            // sur un processus dont on sait, a l'instant meme, qu'il tourne
            // (ronde de correction 2, Ruling A) — et enverrait un `SIGKILL`
            // a l'aveugle si on choisissait de forcer quand meme.
            return .refuse(.verificationImpossible)
        case .recyclee, .disparu:
            // Notre SIGTERM a fait son travail : soit la cible a ete
            // remplacee par un tiers confirme (recyclee), soit elle a fini
            // par disparaitre completement pendant qu'on verifiait de
            // nouveau (disparu). Dans les deux cas, la cible d'origine n'est
            // plus la, et ce n'est pas nous qui forcerons quoi que ce soit.
            return .arrete(force: false)
        }

        // Un processus qui ignore SIGTERM est exactement celui qu'on veut
        // arreter — une boucle de crash ne cooperer pas. SIGKILL ne peut etre
        // ni ignore ni differe.
        switch envoyerSignal(cible.pid, SIGKILL) {
        case .envoye:
            return .arrete(force: true)
        case .cibleAbsente:
            // Partie d'elle-meme entre la reverification et l'envoi : notre
            // SIGTERM (ou autre chose) a suffi.
            return .arrete(force: false)
        case .nonAutorise:
            // Le chemin le plus delicat des deux : notre `SIGTERM` est parti
            // et a pu faire son effet pendant l'attente. Le refus dit que le
            // noyau a dit non a l'escalade, jamais que rien ne s'est passe.
            return .refuse(.refuseParLeNoyau)
        case .echecInconnu:
            return .refuse(.verificationImpossible)
        }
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
                // supplementaire a attendre pour cette seconde garde. Et
                // `KERN_PROC_PID` plutot que la table complete : un seul
                // enregistrement au lieu de toute la table du noyau, pour une
                // fonction appelee jusqu'a deux fois par arret (Ruling 35).
                ProcessSampler.startTime(pid: pid)
            },
            envoyerSignal: { pid, sig in
                guard kill(pid, sig) == 0 else {
                    switch errno {
                    case ESRCH: return .cibleAbsente
                    case EPERM: return .nonAutorise
                    default: return .echecInconnu
                    }
                }
                return .envoye
            },
            estVivant: { pid in Self.estProcessusVivant(pid) })
    }

    /// `kill(pid, 0)` n'envoie aucun signal — 0 est le signal nul standard
    /// pour sonder l'existence et les droits sans rien perturber — mais
    /// teste seulement l'existence du PID et si nous avons le droit de lui
    /// envoyer un signal. `EPERM` veut dire "un processus existe bien a ce
    /// PID, mais il ne nous appartient pas" : le lire comme mort
    /// confondrait un processus root vivant avec un processus disparu, la
    /// meme confusion que Ruling 19 avait fermee pour le nom, rouverte ici
    /// pour la vivacite (ronde de correction 2, Ruling E).
    ///
    /// Extraite en fonction testable independamment de `reelle()` : la
    /// sonder sur un PID reel et vivant (ex. `launchd`, PID 1, toujours
    /// vivant sur macOS) n'envoie jamais rien de plus qu'un signal nul,
    /// contrairement a `arreter(_:)`.
    static func estProcessusVivant(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

// MARK: - Textes des refus

extension KillAction.Refus {
    /// Chaque refus dit la verite et, quand c'est possible, dit quoi faire :
    /// `nonPossede` nomme la commande a taper, faute de quoi l'utilisateur
    /// serait laisse devant une boucle de crash qu'il voit et ne peut pas
    /// arreter.
    ///
    /// Dire la verite suppose de savoir OU tombe chaque refus. Cinq d'entre
    /// eux ne sortent qu'avant tout signal (`pidRecycle`, `disparu`,
    /// `protege`, `soiMeme`, `nonPossede`) et peuvent donc affirmer que rien
    /// n'a ete arrete. Les deux autres (`refuseParLeNoyau`,
    /// `verificationImpossible`) ont un chemin qui survient apres que notre
    /// `SIGTERM` est parti : leur message ne revendique aucune issue, et ne
    /// conseille jamais d'elever les privileges sur un PID dont l'identite est
    /// justement devenue suspecte (voir l'en-tete de `KillAction`).
    ///
    /// Partage entre la liste des processus et la desinstallation : un seul
    /// texte par refus, jamais deux copies qui divergeraient.
    public func message(pid: Int32) -> String {
        switch self {
        case .pidRecycle:
            // « Rien n'a ete arrete » est vrai ici, et seulement ici parmi les
            // refus a deux chemins : `.pidRecycle` ne sort que du premier
            // controle d'identite, avant tout signal (verifie site de retour
            // par site de retour). En revanche la liste des processus ne rafraichit rien —
            // l'instantane lui est passe par le sampler, a sa propre cadence :
            // annoncer un rafraichissement au passe compose etait le meme
            // defaut, une phrase plus forte que ce qui s'est produit.
            return tr("Ce PID a été réattribué à un autre processus depuis l'affichage. "
                    + "Rien n'a été arrêté ; la liste se remettra à jour au prochain relevé.",
                      "This PID has been reassigned to another process since it was displayed. "
                    + "Nothing was stopped; the list will update at the next measurement.")
        case .disparu:
            return tr("Ce processus s'est déjà terminé.", "This process has already ended.")
        case .protege:
            return tr("Processus protégé : son arrêt casserait la session ou le système.",
                      "Protected process: stopping it would break your session or the system.")
        case .nonPossede:
            // Seul chemin : le controle `isOwned`, avant tout signal, sur une
            // identite verifiee juste avant. Le PID est donc encore le bon, et
            // le conseil est sain — c'est meme le seul recours utile.
            return tr("Ce processus ne vous appartient pas. "
                    + "Pour l'arrêter depuis un terminal : sudo kill \(pid)",
                      "This process doesn’t belong to you. "
                    + "To stop it from a terminal: sudo kill \(pid)")
        case .refuseParLeNoyau:
            // Ici, surtout pas `sudo kill` : la cause probable de l'EPERM est
            // un PID reattribue a un processus root, et elever les privileges
            // ferait reussir a la main ce que ce refus vient d'empecher. La
            // phrase ne revendique aucune issue non plus : sur le chemin
            // SIGKILL, notre SIGTERM est deja parti.
            return tr("Le système a refusé le signal : ce PID n'est plus à votre portée "
                    + "et a pu être réattribué à un autre processus. "
                    + "L'issue de l'arrêt est inconnue. "
                    + "Vérifiez d'abord à qui appartient ce PID : ps -p \(pid)",
                      "The system refused the signal: this PID is no longer within your reach "
                    + "and may have been reassigned to another process. "
                    + "The outcome of the stop is unknown. "
                    + "First check who owns this PID: ps -p \(pid)")
        case .soiMeme:
            return tr("C'est le processus de cette application.", "This is the app’s own process.")
        case .verificationImpossible:
            // Ce refus a quatre sites de retour, et un seul est anterieur a
            // tout signal. Sur les trois autres — `kill` qui rend une erreur
            // ininterpretable, et surtout la reidentification d'avant
            // `SIGKILL` — notre `SIGTERM` est deja parti : la cible a pu
            // s'arreter, ou etre en train de le faire. « Rien n'a ete
            // arrete » etait donc faux trois fois sur quatre, a l'ecran.
            // La phrase ci-dessous reste vraie que le signal soit parti ou
            // non : elle ne revendique aucune issue, ce qui est exactement ce
            // que ce refus signifie.
            return tr("Impossible de vérifier l'identité de ce processus : "
                    + "l'arrêt a été interrompu et son issue est inconnue. "
                    + "Vérifiez la liste au prochain relevé.",
                      "Can’t verify the identity of this process: "
                    + "the stop was interrupted and its outcome is unknown. "
                    + "Check the list at the next measurement.")
        }
    }
}
