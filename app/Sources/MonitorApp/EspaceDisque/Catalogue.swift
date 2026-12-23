import Foundation
import MonitorCore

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
    /// Relu a chaque affichage : le catalogue est construit une fois, au
    /// lancement, et ses textes doivent suivre un changement de langue.
    private let texteLibelle: @Sendable () -> String
    private let texteExplication: @Sendable () -> String
    public var libelle: String { texteLibelle() }
    /// Ce que c'est, et ce que coute la suppression.
    public var explication: String { texteExplication() }
    public let racines: [URL]
    public let exclusions: [URL]
    public let action: ActionNettoyage
    public let risque: Risque
    public let aBlanc: MesureABlanc?
    /// L'action ne rend qu'une partie, et rien ne le mesure a blanc (uv).
    public let partiel: Bool
    /// Executable a trouver pour proposer l'entree.
    public let outilRequis: String?

    public init(id: String, libelle: @autoclosure @escaping @Sendable () -> String,
                explication: @autoclosure @escaping @Sendable () -> String, racines: [URL],
                exclusions: [URL], action: ActionNettoyage, risque: Risque,
                aBlanc: MesureABlanc?, partiel: Bool, outilRequis: String?) {
        self.id = id
        self.texteLibelle = libelle
        self.texteExplication = explication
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
                libelle: tr("Simulateurs iOS indisponibles", "Unavailable iOS simulators"),
                explication: tr("Simulateurs dont le runtime n'est plus installé. Les supprimer "
                    + "libère leur espace ; les simulateurs utilisés restent.",
                    "Simulators whose runtime is no longer installed. Removing them frees their space; simulators in use stay."),
                racines: [sous("Library/Developer/CoreSimulator")],
                exclusions: [],
                action: .outil(.simctlSupprimeIndisponibles),
                risque: .sur,
                aBlanc: .simulateurs,
                partiel: false,
                outilRequis: "xcrun"),
            Emplacement(
                id: "deriveesXcode",
                libelle: tr("Données dérivées Xcode", "Xcode derived data"),
                explication: tr("Compilations intermédiaires et index de Xcode. Xcode les "
                    + "reconstruit au prochain build, ce qui peut être plus lent.",
                    "Xcode’s intermediate builds and indexes. Xcode rebuilds them on the next build, which may be slower."),
                racines: [sous("Library/Developer/Xcode/DerivedData")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "docker",
                libelle: tr("Docker : images et conteneurs inutilisés", "Docker: unused images and containers"),
                explication: tr("Supprime les conteneurs arrêtés et leur contenu hors volumes, toutes "
                    + "les images non utilisées par un conteneur (retéléchargées au besoin) et le "
                    + "cache de build. Les volumes sont conservés. Docker.raw ne rétrécit pas tout "
                    + "de suite ; il faut ensuite réduire sa taille dans les réglages de Docker Desktop.",
                    "Removes stopped containers and their contents outside volumes, all images not used by a container (downloaded again when needed) and the build cache. Volumes are kept. Docker.raw does not shrink right away; you then need to reduce its size in Docker Desktop’s settings."),
                racines: [sous("Library/Containers/com.docker.docker/Data/vms/0/data")],
                exclusions: [],
                action: .outil(.dockerPrune),
                risque: .aVerifier,
                aBlanc: .docker,
                partiel: false,
                outilRequis: "docker"),
            Emplacement(
                id: "uv",
                libelle: tr("Cache uv", "uv cache"),
                explication: tr("Paquets Python téléchargés par uv. Les environnements existants "
                    + "restent ; uv retéléchargera ce qui manque. Une partie seulement de "
                    + "l'espace est récupérée : la place récupérée peut être inférieure à la taille "
                    + "affichée.",
                    "Python packages downloaded by uv. Existing environments stay; uv will download again whatever is missing. Only part of the space is reclaimed: the space freed may be less than the size shown."),
                racines: [cacheUv],
                exclusions: [],
                action: .outil(.uvPrune),
                risque: .sur,
                aBlanc: nil,
                partiel: true,
                outilRequis: "uv"),
            Emplacement(
                id: "npm",
                libelle: tr("Cache npm", "npm cache"),
                explication: tr("Archives des paquets npm déjà téléchargées. Les projets existants "
                    + "ne sont pas touchés ; npm retéléchargera au besoin.",
                    "npm package archives already downloaded. Existing projects are not touched; npm will download again when needed."),
                racines: [sous(".npm")],
                exclusions: [],
                action: .outil(.npmNettoie),
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: "npm"),
            Emplacement(
                id: "homebrew",
                libelle: tr("Cache Homebrew", "Homebrew cache"),
                explication: tr("Cache des bouteilles et sources téléchargées par Homebrew. "
                    + "Elles sont retéléchargées au besoin ; les paquets installés ne sont "
                    + "pas touchés.",
                    "Bottles and sources downloaded by Homebrew. They are downloaded again when needed; installed packages are not touched."),
                racines: [cacheBrew],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "gradle",
                libelle: tr("Cache Gradle", "Gradle cache"),
                explication: tr("Dépendances et distributions Gradle. Elles sont retéléchargées à la prochaine compilation. Fermez Android Studio ou arrêtez le démon Gradle avant de nettoyer.",
                    "Gradle dependencies and distributions. They are downloaded again on the next build. Close Android Studio or stop the Gradle daemon before cleaning."),
                racines: [sous(".gradle/caches"), sous(".gradle/wrapper/dists")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cargo",
                libelle: tr("Cache Cargo", "Cargo cache"),
                explication: tr("Sources et archives de crates Rust. Elles sont retéléchargées au prochain « cargo build ».",
                    "Rust crate sources and archives. They are downloaded again on the next “cargo build”."),
                racines: [sous(".cargo/registry"), sous(".cargo/git")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "pubCache",
                libelle: tr("Cache Pub (Dart et Flutter)", "Pub cache (Dart and Flutter)"),
                explication: tr("Paquets Dart et Flutter téléchargés par pub. Ils sont retéléchargés au prochain « pub get » ; les outils activés globalement sont conservés.",
                    "Dart and Flutter packages downloaded by pub. They are downloaded again on the next “pub get”; globally activated tools are kept."),
                racines: [sous(".pub-cache/hosted"), sous(".pub-cache/git")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cocoapods",
                libelle: tr("Dépôt CocoaPods", "CocoaPods repository"),
                explication: tr("Copie locale des spécifications de pods. Le prochain « pod install » la recrée, plus lentement ; les dépôts privés ne reviennent que si le Podfile en déclare la « source ».",
                    "Local copy of pod specs. The next “pod install” recreates it, more slowly; private repositories only come back if the Podfile declares their “source”."),
                racines: [sous(".cocoapods/repos")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "bun",
                libelle: tr("Cache Bun", "Bun cache"),
                explication: tr("Paquets téléchargés par Bun. Ils sont retéléchargés au prochain « bun install ».",
                    "Packages downloaded by Bun. They are downloaded again on the next “bun install”."),
                racines: [sous(".bun/install/cache")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "goModules",
                libelle: tr("Modules Go", "Go modules"),
                explication: tr("Modules Go téléchargés. Ce cache est en lecture seule, d'où la commande officielle de Go pour le vider ; les modules sont retéléchargés à la prochaine compilation.",
                    "Downloaded Go modules. This cache is read-only, hence Go’s official command to empty it; the modules are downloaded again on the next build."),
                racines: [sous("go/pkg/mod")],
                exclusions: [],
                action: .outil(.goNettoieModules),
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: "go"),
            Emplacement(
                id: "huggingface",
                libelle: tr("Hugging Face : modèles et jeux de données", "Hugging Face: models and datasets"),
                explication: tr("Modèles et jeux de données téléchargés par les bibliothèques Hugging Face, souvent plusieurs Go. Ils sont retéléchargés au prochain usage ; votre jeton de connexion et vos réglages sont conservés.",
                    "Models and datasets downloaded by the Hugging Face libraries, often several GB. They are downloaded again on next use; your login token and settings are kept."),
                racines: [sous(".cache/huggingface/hub"), sous(".cache/huggingface/datasets"), sous(".cache/huggingface/xet")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "deviceSupport",
                libelle: tr("Symboles d'appareils iOS", "iOS device symbols"),
                explication: tr("Symboles copiés depuis vos iPhone et iPad. Xcode les recopie à la prochaine connexion de l'appareil, sauf ceux des versions d'iOS que l'appareil n'a plus : les anciens rapports de plantage deviennent plus difficiles à lire.",
                    "Symbols copied from your iPhone and iPad. Xcode copies them again the next time the device is connected, except those for iOS versions the device no longer has: older crash reports become harder to read."),
                racines: [sous("Library/Developer/Xcode/iOS DeviceSupport")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cachesOutils",
                libelle: tr("Autres caches d'outils", "Other tool caches"),
                explication: tr("Caches des outils sous ~/.cache, hors uv et Hugging Face. Chaque sous-dossier est "
                    + "un cache : les outils le reconstruisent au besoin.",
                    "Tool caches under ~/.cache, except uv and Hugging Face. Each subfolder is a cache: the tools rebuild it when needed."),
                racines: [sous(".cache")],
                exclusions: [cacheUv, cacheHuggingface],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "cachesApplications",
                libelle: tr("Caches d'applications", "App caches"),
                explication: tr("Caches des applications sous ~/Library/Caches, hors Homebrew. "
                    + "Les applications les reconstruisent ; un premier lancement peut être "
                    + "plus lent.",
                    "App caches under ~/Library/Caches, except Homebrew. The apps rebuild them; a first launch may be slower."),
                racines: [sous("Library/Caches")],
                exclusions: [cacheBrew],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "journaux",
                libelle: tr("Journaux", "Logs"),
                explication: tr("Journaux des applications, dans ~/Library/Logs. Utiles pour "
                    + "diagnostiquer un problème récent ; leur suppression est définitive.",
                    "App logs, in ~/Library/Logs. Useful for diagnosing a recent problem; deleting them is permanent."),
                racines: [sous("Library/Logs")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .sur,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "corbeille",
                libelle: tr("Corbeille", "Trash"),
                explication: tr("Vide la Corbeille : les fichiers qu'elle contient sont supprimés "
                    + "définitivement. Vérifiez qu'elle ne contient rien d'utile.",
                    "Empties the Trash: the files in it are deleted permanently. Check that it holds nothing useful."),
                racines: [sous(".Trash")],
                exclusions: [],
                action: .supprimerContenu,
                risque: .aVerifier,
                aBlanc: nil,
                partiel: false,
                outilRequis: nil),
            Emplacement(
                id: "telechargements",
                libelle: tr("Téléchargements", "Downloads"),
                explication: tr("Dossier ~/Downloads. Rien n'est supprimé depuis cette fenêtre : "
                    + "le bouton ouvre le dossier dans le Finder pour que vous choisissiez quoi "
                    + "garder.",
                    "The ~/Downloads folder. Nothing is deleted from this window: the button opens the folder in Finder so you can choose what to keep."),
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
