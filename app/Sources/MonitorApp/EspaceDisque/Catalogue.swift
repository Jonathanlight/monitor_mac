import Foundation

/// Niveau de risque affiche pour une entree : sur, a verifier, ou lecture seule.
public enum Risque: Sendable {
    case sur
    case aVerifier
    case lectureSeule
}

/// Ce que fait le bouton d'une entree.
public enum ActionNettoyage: Sendable, Equatable {
    /// Supprime le contenu des racines, en epargnant les exclusions.
    case supprimerContenu
    /// Lance une commande d'outil (constante, jamais de shell).
    case outil(OutilCommande)
    /// Ouvre le dossier dans le Finder, sans rien supprimer.
    case afficherDansFinder
}

/// Source de la mesure a blanc d'une entree, quand elle en a une.
public enum MesureABlanc: Sendable, Equatable {
    case simulateurs
    case docker
}

/// Une ligne du diagnostic d'espace disque. Deux entrees sont egales si elles
/// ont le meme identifiant.
public struct Emplacement: Identifiable, Equatable, Sendable {
    public let id: String
    public let libelle: String
    /// Ce que c'est, et ce que coute la suppression.
    public let explication: String
    public let racines: [URL]
    public let exclusions: [URL]
    public let action: ActionNettoyage
    public let risque: Risque
    public let aBlanc: MesureABlanc?
    /// L'action ne rend qu'une partie, et rien ne le mesure a blanc (uv).
    public let partiel: Bool
    /// Executable a trouver pour proposer l'entree.
    public let outilRequis: String?

    public init(id: String, libelle: String, explication: String, racines: [URL],
                exclusions: [URL], action: ActionNettoyage, risque: Risque,
                aBlanc: MesureABlanc?, partiel: Bool, outilRequis: String?) {
        self.id = id
        self.libelle = libelle
        self.explication = explication
        self.racines = racines
        self.exclusions = exclusions
        self.action = action
        self.risque = risque
        self.aBlanc = aBlanc
        self.partiel = partiel
        self.outilRequis = outilRequis
    }

    public static func == (gauche: Emplacement, droite: Emplacement) -> Bool {
        gauche.id == droite.id
    }
}

/// Le catalogue des emplacements proposes par defaut. Tous les chemins sont
/// relatifs au dossier personnel passe en argument.
public enum Catalogue {

    public static func standard(home: URL) -> [Emplacement] {
        func sous(_ chemin: String) -> URL {
            home.appendingPathComponent(chemin)
        }
        let cacheUv = sous(".cache/uv")
        let cacheHuggingface = sous(".cache/huggingface")
        let cacheBrew = sous("Library/Caches/Homebrew")

        return [
            Emplacement(
                id: "simulateurs",
                libelle: "Simulateurs iOS indisponibles",
                explication: "Simulateurs dont le runtime n'est plus installé. Les supprimer "
                    + "libère leur espace ; les simulateurs utilisés restent.",
                racines: [sous("Library/Developer/CoreSimulator")],
                exclusions: [],
                action: .outil(.simctlSupprimeIndisponibles),
                risque: .sur,
                aBlanc: .simulateurs,
                partiel: false,
                outilRequis: "xcrun"),
            Emplacement(
                id: "deriveesXcode",
                libelle: "Données dérivées Xcode",
                explication: "Compilations intermédiaires et index de Xcode. Xcode les "
                    + "reconstruit au prochain build, ce qui peut être plus lent.",
                racines: [sous("Library/Developer/Xcode/DerivedData")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "docker",
                libelle: "Docker : images et conteneurs inutilisés",
                explication: "Supprime les conteneurs arrêtés et leur contenu hors volumes, toutes "
                    + "les images non utilisées par un conteneur (retéléchargées au besoin) et le "
                    + "cache de build. Les volumes sont conservés. Docker.raw ne rétrécit pas tout "
                    + "de suite ; il faut ensuite réduire sa taille dans les réglages de Docker Desktop.",
                racines: [sous("Library/Containers/com.docker.docker/Data/vms/0/data")],
                exclusions: [],
                action: .outil(.dockerPrune),
                risque: .aVerifier,
                aBlanc: .docker,
                partiel: false,
                outilRequis: "docker"),
            Emplacement(
                id: "uv",
                libelle: "Cache uv",
                explication: "Paquets Python téléchargés par uv. Les environnements existants "
                    + "restent ; uv retéléchargera ce qui manque. Une partie seulement de "
                    + "l'espace est récupérée : la place récupérée peut être inférieure à la taille "
                    + "affichée.",
                racines: [cacheUv],
                exclusions: [],
                action: .outil(.uvPrune),
                risque: .sur,
                aBlanc: nil,
                partiel: true,
                outilRequis: "uv"),
            Emplacement(
                id: "npm",
                libelle: "Cache npm",
                explication: "Archives des paquets npm déjà téléchargées. Les projets existants "
                    + "ne sont pas touchés ; npm retéléchargera au besoin.",
                racines: [sous(".npm")],
                exclusions: [],
                action: .outil(.npmNettoie),
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: "npm"),
            Emplacement(
                id: "homebrew",
                libelle: "Cache Homebrew",
                explication: "Cache des bouteilles et sources téléchargées par Homebrew. "
                    + "Elles sont retéléchargées au besoin ; les paquets installés ne sont "
                    + "pas touchés.",
                racines: [cacheBrew],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "gradle",
                libelle: "Cache Gradle",
                explication: "Dépendances et distributions Gradle. Elles sont retéléchargées à la prochaine compilation. Fermez Android Studio ou arrêtez le démon Gradle avant de nettoyer.",
                racines: [sous(".gradle/caches"), sous(".gradle/wrapper/dists")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cargo",
                libelle: "Cache Cargo",
                explication: "Sources et archives de crates Rust. Elles sont retéléchargées au prochain « cargo build ».",
                racines: [sous(".cargo/registry"), sous(".cargo/git")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "pubCache",
                libelle: "Cache Pub (Dart et Flutter)",
                explication: "Paquets Dart et Flutter téléchargés par pub. Ils sont retéléchargés au prochain « pub get » ; les outils activés globalement sont conservés.",
                racines: [sous(".pub-cache/hosted"), sous(".pub-cache/git")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cocoapods",
                libelle: "Dépôt CocoaPods",
                explication: "Copie locale des spécifications de pods. Le prochain « pod install » la recrée, plus lentement ; les dépôts privés ne reviennent que si le Podfile en déclare la « source ».",
                racines: [sous(".cocoapods/repos")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "bun",
                libelle: "Cache Bun",
                explication: "Paquets téléchargés par Bun. Ils sont retéléchargés au prochain « bun install ».",
                racines: [sous(".bun/install/cache")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "goModules",
                libelle: "Modules Go",
                explication: "Modules Go téléchargés. Ce cache est en lecture seule, d'où la commande officielle de Go pour le vider ; les modules sont retéléchargés à la prochaine compilation.",
                racines: [sous("go/pkg/mod")],
                exclusions: [],
                action: .outil(.goNettoieModules),
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: "go"),
            Emplacement(
                id: "huggingface",
                libelle: "Hugging Face : modèles et jeux de données",
                explication: "Modèles et jeux de données téléchargés par les bibliothèques Hugging Face, souvent plusieurs Go. Ils sont retéléchargés au prochain usage ; votre jeton de connexion et vos réglages sont conservés.",
                racines: [sous(".cache/huggingface/hub"), sous(".cache/huggingface/datasets"), sous(".cache/huggingface/xet")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "deviceSupport",
                libelle: "Symboles d'appareils iOS",
                explication: "Symboles copiés depuis vos iPhone et iPad. Xcode les recopie à la prochaine connexion de l'appareil, sauf ceux des versions d'iOS que l'appareil n'a plus : les anciens rapports de plantage deviennent plus difficiles à lire.",
                racines: [sous("Library/Developer/Xcode/iOS DeviceSupport")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cachesOutils",
                libelle: "Autres caches d'outils",
                explication: "Caches des outils sous ~/.cache, hors uv et Hugging Face. Chaque sous-dossier est "
                    + "un cache : les outils le reconstruisent au besoin.",
                racines: [sous(".cache")],
                exclusions: [cacheUv, cacheHuggingface],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cachesApplications",
                libelle: "Caches d'applications",
                explication: "Caches des applications sous ~/Library/Caches, hors Homebrew. "
                    + "Les applications les reconstruisent ; un premier lancement peut être "
                    + "plus lent.",
                racines: [sous("Library/Caches")],
                exclusions: [cacheBrew],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "journaux",
                libelle: "Journaux",
                explication: "Journaux des applications, dans ~/Library/Logs. Utiles pour "
                    + "diagnostiquer un problème récent ; leur suppression est définitive.",
                racines: [sous("Library/Logs")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "corbeille",
                libelle: "Corbeille",
                explication: "Vide la Corbeille : les fichiers qu'elle contient sont supprimés "
                    + "définitivement. Vérifiez qu'elle ne contient rien d'utile.",
                racines: [sous(".Trash")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "telechargements",
                libelle: "Téléchargements",
                explication: "Dossier ~/Downloads. Rien n'est supprimé depuis cette fenêtre : "
                    + "le bouton ouvre le dossier dans le Finder pour que vous choisissiez quoi "
                    + "garder.",
                racines: [sous("Downloads")],
                exclusions: [],
                action: .afficherDansFinder,
                risque: .lectureSeule,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
        ]
    }
}
