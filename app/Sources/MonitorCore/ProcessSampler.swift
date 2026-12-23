import Darwin
import Foundation

public struct RawProcess: Sendable, Equatable {
    public let pid: Int32
    public let uid: uid_t
    public let name: String
    public let cpuSeconds: Double
    public let rssMB: Int
    /// `nil` si `ProcessSampler.startTimes()` n'a pas trouve ce PID (sysctl
    /// echoue, ou processus disparu entre le `ps` et la lecture sysctl).
    public let startedAt: Date?

    public init(pid: Int32, uid: uid_t, name: String, cpuSeconds: Double,
                rssMB: Int, startedAt: Date? = nil) {
        self.pid = pid; self.uid = uid; self.name = name
        self.cpuSeconds = cpuSeconds; self.rssMB = rssMB; self.startedAt = startedAt
    }
}

public struct ProcessRate: Sendable, Equatable {
    public let pid: Int32
    public let uid: uid_t
    public let name: String
    public let cpuPercent: Double
    public let memMB: Int
    public let startedAt: Date?

    public init(pid: Int32, uid: uid_t, name: String, cpuPercent: Double,
                memMB: Int, startedAt: Date? = nil) {
        self.pid = pid; self.uid = uid; self.name = name
        self.cpuPercent = cpuPercent; self.memMB = memMB; self.startedAt = startedAt
    }
}

/// Un releve de `ps`, et la seule chose qui distingue un releve mesure d'un
/// releve qui ne mesure rien.
///
/// Le tout premier releve n'a pas de reference precedente : `computePercent`
/// rend zero pour chaque processus, par construction. Ce n'est pas une machine
/// au repos, c'est une absence de mesure — et l'annoncer comme une mesure est
/// exactement la faute que ce projet interdit. L'information voyage avec le
/// releve plutot que dans une propriete a consulter avant l'appel : ainsi
/// l'appelant ne peut pas la lire trop tard, quand `sample()` a deja pose sa
/// reference (revue finale, C1).
public struct ProcessReleve: Sendable, Equatable {
    public let rates: [ProcessRate]
    /// Vrai quand ce releve n'avait aucune reference : tous ses taux valent
    /// zero et aucun d'eux ne mesure quoi que ce soit.
    public let amorcage: Bool
}

/// Lit la liste des processus via `ps`.
///
/// Les API natives seraient plus rapides, mais macOS refuse `proc_pid_rusage`
/// et `proc_pidinfo` sur les processus d'un autre utilisateur : 445 lisibles
/// sur 750, et les absents sont WindowServer, kernel_task et launchd, soit les
/// premiers consommateurs. Une liste amputee de son sommet ne vaut rien pour un
/// moniteur.
public final class ProcessSampler: @unchecked Sendable {

    // Le releve precedent complet (pas seulement le temps cumule) : un delta
    // de temps CPU ne veut rien dire si le PID a ete recycle entre-temps.
    private var previous: [Int32: RawProcess] = [:]
    private var previousDate: Date?

    public init() {}

    /// Le prochain `sample()` redevient un amorcage.
    public func reinitialiser() {
        previous = [:]
        previousDate = nil
    }

    /// `ps` n'a pas repondu dans les temps, ou pas repondu du tout. C'est une
    /// absence de mesure, jamais une liste vide : une liste vide se lirait
    /// comme une machine sans processus, donc parfaitement calme.
    public struct PsIllisible: Error {}

    /// Borne de duree de `ps` (revue finale, I5).
    ///
    /// `ps` etait le seul des trois sous-processus du moteur a ne pas passer
    /// par `GuardedProcess`, alors que deux commentaires affirmaient le
    /// contraire. C'est aussi le plus expose : il tourne toutes les 2 a 15
    /// secondes pendant des heures, la ou `system_profiler` ne tourne qu'une
    /// fois. Un `ps` coince sur un verrou de la table des processus — ce qui
    /// arrive precisement sur la machine en detresse que cet outil existe pour
    /// observer — bloquait definitivement un fil du pool cooperatif.
    ///
    /// 5 s puis 6 s : vingt fois le cout mesure sur machine bridee (250 ms a
    /// 1,5 s), assez large pour ne jamais couper une mesure lente, assez court
    /// pour qu'un blocage se voie au tour suivant.
    static let softTimeout: TimeInterval = 5
    static let hardTimeout: TimeInterval = 6

    public func raw() throws -> [RawProcess] {
        // `time` est le temps CPU cumule : c'est lui qui permet un taux par
        // difference. La colonne `%cpu` de ps rapporte une moyenne depuis le
        // lancement du processus, ce qui masque un pic recent comme une
        // accalmie — elle est inutilisable pour un moniteur.
        // `uid` s'insere entre `pid` et `time` : c'est l'uid numerique, jamais
        // le nom d'utilisateur, que `ps` tronque et que deux comptes peuvent
        // partager en prefixe.
        guard let data = GuardedProcess.run(executable: "/bin/ps",
                                            arguments: ["-Ao", "pid,uid,time,rss,comm"],
                                            softTimeout: Self.softTimeout,
                                            hardTimeout: Self.hardTimeout)
        else { throw PsIllisible() }
        let procs = Self.parse(String(decoding: data, as: UTF8.self))
        // Deux appels distincts (le sous-processus `ps`, puis ce sysctl en
        // processus) ne sont jamais rigoureusement au meme instant : un
        // processus lance entre les deux n'a pas de date ici, un processus
        // mort entre les deux n'apparait plus dans `starts`. Dans les deux
        // cas `startedAt` reste `nil` plutot que d'inventer une date — voir
        // le commentaire de `ProcessSample.startedAt`.
        let starts = Self.startTimes()
        return procs.map { p in
            RawProcess(pid: p.pid, uid: p.uid, name: p.name,
                      cpuSeconds: p.cpuSeconds, rssMB: p.rssMB,
                      startedAt: starts[p.pid])
        }
    }

    /// Date de lancement de chaque processus vivant, lue par sysctl
    /// (`KERN_PROC_ALL`), en processus et sans fork.
    ///
    /// `ps -o lstart` rendrait la meme information sous forme de texte
    /// destine a l'affichage (format et fuseau varient) : la regle qui
    /// interdit de deriver une donnee d'une chaine d'affichage s'applique
    /// ici precisement parce que la mesure existe ailleurs, via
    /// `kinfo_proc.kp_proc.p_starttime` (meme raisonnement que
    /// `PowerMetrics.thermalWarningRecorded`, pour la raison inverse : ici
    /// la mesure structuree existe, donc on ne touche pas au texte).
    ///
    /// Rendu vide si l'appel sysctl echoue : les dates de lancement
    /// deviennent alors indisponibles pour ce tour, pas une erreur fatale —
    /// `raw()` continue de fonctionner sans elles, `startedAt` restant `nil`
    /// pour chaque processus concerne.
    ///
    /// Deux appels sysctl successifs : le premier dimensionne, le second
    /// remplit. Sans marge entre les deux, une machine qui lance des
    /// processus en rafale — le cas d'usage meme de ce produit — peut faire
    /// grandir la table pile entre les deux appels ; le noyau rend alors
    /// `ENOMEM` et TOUTES les dates disparaissent pour ce tour, exactement
    /// quand la garde de `KillAction` sert le plus (ronde de correction 2,
    /// Ruling D). Une marge d'un huitieme absorbe une rafale ordinaire ; une
    /// seule relance avec une taille fraichement mesuree couvre le reste.
    public static func startTimes() -> [Int32: Date] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        for tentative in 1...2 {
            var size = 0
            guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0
            else { return [:] }

            let margin = size / 8
            let requested = size + margin
            var list = [kinfo_proc](repeating: kinfo_proc(),
                                    count: requested / MemoryLayout<kinfo_proc>.stride)
            // La longueur declaree a sysctl doit etre celle reellement
            // allouee (`list.count * stride`), pas `requested` : les deux ne
            // coincident que si `requested` est un multiple exact de
            // `stride`, ce qui n'est pas garanti. Declarer une longueur
            // superieure a l'allocation reelle, meme de quelques centaines
            // d'octets, revient a autoriser le noyau a ecrire hors du
            // tampon — un comportement indefini, dans du code qui existe
            // precisement pour rendre le composant plus sur (ronde de
            // correction 3).
            var bufferSize = list.count * MemoryLayout<kinfo_proc>.stride
            let status = list.withUnsafeMutableBytes { buf -> Int32 in
                sysctl(&mib, u_int(mib.count), buf.baseAddress, &bufferSize, nil, 0)
            }
            if status == 0 {
                let actual = bufferSize / MemoryLayout<kinfo_proc>.stride
                var result: [Int32: Date] = [:]
                for i in 0..<actual {
                    let kp = list[i]
                    let tv = kp.kp_proc.p_starttime
                    guard tv.tv_sec > 0 else { continue }
                    let seconds = TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000
                    result[kp.kp_proc.p_pid] = Date(timeIntervalSince1970: seconds)
                }
                return result
            }
            guard errno == ENOMEM, tentative == 1 else { return [:] }
            // ENOMEM malgre la marge : la rafale a continue pendant qu'on
            // remplissait. Une seule relance, avec une taille fraichement
            // mesuree au tour suivant de la boucle.
        }
        return [:]
    }

    /// Date de lancement d'un seul processus, par `KERN_PROC_PID`.
    ///
    /// `startTimes()` ci-dessus lit toute la table du noyau — de l'ordre de
    /// 800 enregistrements et de plusieurs centaines de kilo-octets, plus le
    /// dictionnaire construit par-dessus. `KillAction` n'a besoin que d'un
    /// PID, jusqu'a deux fois par arret (avant `SIGTERM`, puis avant
    /// `SIGKILL`) : `KERN_PROC_PID` rend ce seul enregistrement, sans
    /// allocation proportionnelle a la charge de la machine — precisement
    /// quand cette machine est saturee (Ruling 35).
    ///
    /// Rend `nil` si le PID n'existe pas ou si sysctl echoue. Le noyau repond
    /// alors **avec succes** et une taille nulle, d'ou le controle explicite
    /// sur la taille rendue : sans lui, un `kinfo_proc` jamais rempli passerait
    /// pour une date valide.
    public static func startTime(pid: Int32) -> Date? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var kp = kinfo_proc()
        var taille = MemoryLayout<kinfo_proc>.stride
        let statut = withUnsafeMutablePointer(to: &kp) { pointeur -> Int32 in
            sysctl(&mib, u_int(mib.count), pointeur, &taille, nil, 0)
        }
        guard statut == 0, taille >= MemoryLayout<kinfo_proc>.size else { return nil }
        let tv = kp.kp_proc.p_starttime
        guard tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec)
                                         + TimeInterval(tv.tv_usec) / 1_000_000)
    }

    /// Reduit un chemin d'executable a son dernier composant, ex.
    /// "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ->
    /// "Google Chrome".
    ///
    /// Fonction unique et partagee entre `parse` (ci-dessous) et
    /// `KillAction.reelle()` : deux implementations de la meme regle
    /// existaient, avec des replis deja divergents sur un chemin degenere
    /// (ronde de correction 1, Ruling 21) — si l'une des deux avait ete
    /// modifiee seule, tous les arrets auraient fini par accuser un
    /// recyclage de PID a tort, avec une suite de tests restee verte
    /// puisque rien ne couvrait `KillAction.reelle()`.
    ///
    /// Repli sur le chemin entier quand aucun "/" n'y figure (nom deja nu)
    /// ou quand le chemin est degenere (ex. "/" seul, sans composant apres
    /// le dernier separateur) : la fonction ne rend jamais une chaine vide
    /// pour un chemin non vide.
    public static func normalizedName(from path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    public static func parse(_ output: String) -> [RawProcess] {
        var result: [RawProcess] = []
        let allLines = output.split(separator: "\n")
        // `raw()` fournit toujours l'entete de `ps`, mais `parse(_:)` est une
        // API publique : ne retirer la premiere ligne que si c'est bien un
        // entete (elle ne commence pas par un chiffre une fois les espaces de
        // tete supprimes), sinon la seule ligne de donnees serait perdue.
        let firstLooksLikeHeader = allLines.first.map { line -> Bool in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.first?.isNumber != true
        } ?? false
        let lines = firstLooksLikeHeader ? allLines.dropFirst() : allLines[...]
        for line in lines {
            // Quatre premiers champs numeriques (pid, uid, time, rss), puis le
            // reste est le chemin — qui peut contenir des espaces, d'ou le
            // decoupage borne.
            let parts = line.split(separator: " ", maxSplits: 4,
                                   omittingEmptySubsequences: true)
            guard parts.count == 5,
                  let pid = Int32(parts[0]),
                  let uid = uid_t(parts[1]),
                  let rssKB = Int(parts[3]),
                  let seconds = parseTime(String(parts[2]))
            else { continue }

            let path = parts[4].trimmingCharacters(in: .whitespaces)
            let name = normalizedName(from: path)
            guard !name.isEmpty else { continue }

            result.append(RawProcess(pid: pid, uid: uid, name: name,
                                     cpuSeconds: seconds,
                                     rssMB: rssKB / 1024))
        }
        return result
    }

    /// `ps` ecrit les durees en `MM:SS.ss` ou `HH:MM:SS` selon leur longueur.
    /// `ps` n'emet jamais de duree sans `:` ; l'exiger evite qu'un champ
    /// numerique errone (colonne decalee sur une ligne malformee) ne soit
    /// pris pour un temps en secondes.
    static func parseTime(_ s: String) -> Double? {
        guard s.contains(":") else { return nil }
        let parts = s.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total: Double = 0
        for part in parts {
            guard let v = Double(part) else { return nil }
            total = total * 60 + v
        }
        return total
    }

    /// Taux CPU entre deux releves d'un meme PID. Isole en fonction pure pour
    /// etre teste sans dependre d'un vrai sous-processus `ps`.
    ///
    /// Un PID recycle entre deux echantillons produirait un delta invente si
    /// on comparait aveuglement les temps cumules : deux garde-fous, aucun ne
    /// suffisant seul.
    /// - Le nom doit correspondre : un nom different au meme PID signifie un
    ///   autre processus, taux a zero comme pour un nouveau venu.
    /// - Le temps CPU cumule ne decroit jamais pour un meme processus : s'il a
    ///   baisse, c'est forcement un autre processus, meme homonyme (courant
    ///   avec des processus auxiliaires relances en boucle).
    static func computePercent(previous: RawProcess?, current: RawProcess,
                                elapsed: TimeInterval) -> Double {
        guard elapsed > 0, let before = previous else { return 0 }
        guard before.name == current.name else { return 0 }
        guard current.cpuSeconds >= before.cpuSeconds else { return 0 }
        let delta = current.cpuSeconds - before.cpuSeconds
        guard delta > 0 else { return 0 }
        return delta / elapsed * 100
    }

    /// Taux d'occupation depuis l'echantillon precedent. Le premier appel
    /// renvoie zero partout — sans point de comparaison, tout chiffre serait
    /// invente — et le signale par `ProcessReleve.amorcage`, pour qu'aucun
    /// appelant ne prenne ces zeros pour une mesure.
    public func sample() throws -> ProcessReleve {
        let now = Date()
        let amorcage = previousDate == nil
        let procs = try raw()

        var rates: [ProcessRate] = []
        let elapsed = previousDate.map { now.timeIntervalSince($0) } ?? 0

        for p in procs {
            let percent = Self.computePercent(previous: previous[p.pid],
                                              current: p, elapsed: elapsed)
            rates.append(ProcessRate(pid: p.pid, uid: p.uid, name: p.name,
                                     cpuPercent: percent, memMB: p.rssMB,
                                     startedAt: p.startedAt))
        }

        previous = Dictionary(procs.map { ($0.pid, $0) },
                              uniquingKeysWith: { a, _ in a })
        previousDate = now
        return ProcessReleve(rates: rates, amorcage: amorcage)
    }
}

// MARK: - Echantillon d'un seul PID

extension ProcessSample {
    /// Regle unique qui fait d'un taux mesure un `ProcessSample` : score,
    /// culpabilite, protection et propriete. Partagee entre le releve complet
    /// (`NativeSource.refreshProcesses`) et l'echantillon d'un seul PID
    /// (`ProcessSampler.echantillon(pid:)`) : deux copies de la meme regle
    /// finiraient par diverger, et c'est `isProtected`/`isOwned` qui
    /// decident si `KillAction` frappe.
    public init(releve r: ProcessRate, uidCourant: uid_t) {
        let sc = Scoring.score(cpu: r.cpuPercent, memMB: r.memMB)
        self.init(pid: r.pid, name: r.name, cpu: r.cpuPercent, memMB: r.memMB,
                  score: sc,
                  guilty: Scoring.isGuilty(score: sc, cpu: r.cpuPercent, memMB: r.memMB),
                  isProtected: Scoring.isProtected(name: r.name, pid: r.pid),
                  isOwned: r.uid == uidCourant,
                  startedAt: r.startedAt)
    }
}

extension ProcessSampler {
    /// Echantillon d'un seul PID, lu comme le fait le releve complet : `ps`
    /// au meme format, la meme analyse, la date de lancement par sysctl, et
    /// la meme construction de `ProcessSample`.
    ///
    /// Une seule lecture ne donne aucun taux : `cpu` vaut zero et ne mesure
    /// rien. Cet echantillon sert a `KillAction` (identite, protection,
    /// propriete), jamais a l'affichage.
    ///
    /// `nil` si `ps` n'a pas repondu dans les temps ou si le PID n'existe
    /// plus.
    public static func echantillon(pid: Int32) -> ProcessSample? {
        guard let data = GuardedProcess.run(executable: "/bin/ps",
                                            arguments: ["-p", String(pid), "-o", "pid,uid,time,rss,comm"],
                                            softTimeout: 2, hardTimeout: 3)
        else { return nil }
        return echantillon(pid: pid, sortiePs: String(decoding: data, as: UTF8.self),
                           startedAt: startTime(pid: pid), uidCourant: getuid())
    }

    /// Partie pure de `echantillon(pid:)`, testable sur une sortie de `ps`
    /// figee. Seule une ligne portant exactement ce PID est retenue.
    public static func echantillon(pid: Int32, sortiePs: String, startedAt: Date?,
                                   uidCourant: uid_t) -> ProcessSample? {
        guard let p = parse(sortiePs).first(where: { $0.pid == pid }) else { return nil }
        let taux = ProcessRate(pid: p.pid, uid: p.uid, name: p.name, cpuPercent: 0,
                               memMB: p.rssMB, startedAt: startedAt)
        return ProcessSample(releve: taux, uidCourant: uidCourant)
    }
}
