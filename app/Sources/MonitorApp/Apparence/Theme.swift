import Foundation
import MonitorCore

// Reglages d'apparence : le theme et la variante propre a chaque theme.
// Valeurs lues dans UserDefaults par leur raw value ; toute valeur absente
// ou inconnue retombe sur le defaut.

public enum Theme: String, CaseIterable, Sendable {
    case cartesSombres, clairEpure, consoleNeon

    public var nom: String {
        switch self {
        case .cartesSombres: return tr("Cartes sombres", "Dark Cards")
        case .clairEpure: return tr("Clair épuré", "Clean Light")
        case .consoleNeon: return tr("Console néon", "Neon Console")
        }
    }

    public static let parDefaut = Theme.cartesSombres
}

public enum AccentCartes: String, CaseIterable, Sendable {
    case indigo, violet, cyan

    public var nom: String {
        switch self {
        case .indigo: return tr("Indigo", "Indigo")
        case .violet: return tr("Violet", "Purple")
        case .cyan: return tr("Cyan", "Cyan")
        }
    }

    public static let parDefaut = AccentCartes.indigo
}

public enum ApparenceClair: String, CaseIterable, Sendable {
    case auto, clair, sombre

    public var nom: String {
        switch self {
        case .auto: return tr("Auto", "Auto")
        case .clair: return tr("Clair", "Light")
        case .sombre: return tr("Sombre", "Dark")
        }
    }

    public static let parDefaut = ApparenceClair.auto
}

public enum CouleurConsole: String, CaseIterable, Sendable {
    case vert, ambre, bleu

    public var nom: String {
        switch self {
        case .vert: return tr("Vert", "Green")
        case .ambre: return tr("Ambre", "Amber")
        case .bleu: return tr("Bleu", "Blue")
        }
    }

    public static let parDefaut = CouleurConsole.vert
}

public struct ReglagesApparence: Equatable, Sendable {
    public static let cleTheme = "theme"
    public static let cleAccent = "variante.cartesSombres"
    public static let cleApparence = "variante.clairEpure"
    public static let cleCouleur = "variante.consoleNeon"

    public var theme: Theme
    public var accent: AccentCartes
    public var apparence: ApparenceClair
    public var couleur: CouleurConsole

    public init(theme: Theme, accent: AccentCartes, apparence: ApparenceClair, couleur: CouleurConsole) {
        self.theme = theme
        self.accent = accent
        self.apparence = apparence
        self.couleur = couleur
    }

    /// Depuis les valeurs brutes enregistrees (celles que lit `@AppStorage`) :
    /// seul endroit ou s'appliquent les regles de repli.
    public init(theme: String?, accent: String?, apparence: String?, couleur: String?) {
        self.theme = theme.flatMap(Theme.init(rawValue:)) ?? .parDefaut
        self.accent = accent.flatMap(AccentCartes.init(rawValue:)) ?? .parDefaut
        self.apparence = apparence.flatMap(ApparenceClair.init(rawValue:)) ?? .parDefaut
        self.couleur = couleur.flatMap(CouleurConsole.init(rawValue:)) ?? .parDefaut
    }

    public init(lire defaults: UserDefaults) {
        self.init(theme: defaults.string(forKey: Self.cleTheme),
                  accent: defaults.string(forKey: Self.cleAccent),
                  apparence: defaults.string(forKey: Self.cleApparence),
                  couleur: defaults.string(forKey: Self.cleCouleur))
    }
}
