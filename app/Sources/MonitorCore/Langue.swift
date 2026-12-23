import Foundation

/// Langue de l'interface : francais ou anglais.
///
/// Les deux textes sont ecrits cote a cote dans le code (`tr`), pas dans des
/// fichiers de traduction : le choix fait dans les Reglages s'applique tout de
/// suite, sans relancer l'app, ce que la localisation par bundle ne permet
/// pas. Le francais reste la langue de reference : c'est lui que les tests
/// verifient mot pour mot.
public enum Langue: String, CaseIterable, Sendable {
    case francais = "fr"
    case anglais = "en"

    /// Cle des preferences : « fr », « en », ou absente pour suivre le systeme.
    public static let cle = "langue"

    private static let verrou = NSLock()
    /// Protege par `verrou` : lue depuis les taches d'arriere-plan (parcours
    /// du disque, nettoyages) qui construisent des messages.
    nonisolated(unsafe) private static var _courante: Langue = initiale()

    /// Langue en vigueur. Changee par la fenetre principale quand le reglage
    /// change ; les textes deja construits gardent la leur jusqu'au suivant.
    public static var courante: Langue {
        get { verrou.lock(); defer { verrou.unlock() }; return _courante }
        set { verrou.lock(); _courante = newValue; verrou.unlock() }
    }

    /// Langue d'un reglage : la sienne s'il en nomme une, sinon celle du
    /// systeme, francais pour un systeme en francais et anglais pour tout le
    /// reste.
    public static func resolue(reglage: String?,
                               preferees: [String] = Locale.preferredLanguages) -> Langue {
        if let reglage, let langue = Langue(rawValue: reglage) { return langue }
        return preferees.first?.hasPrefix("fr") == true ? .francais : .anglais
    }

    /// Resout un reglage et en fait la langue en vigueur. Utilisable dans le
    /// `body` d'une vue, avant ses textes.
    @discardableResult
    public static func appliquer(reglage: String?) -> Langue {
        let langue = resolue(reglage: reglage)
        courante = langue
        return langue
    }

    /// Sous XCTest, francais quel que soit le systeme : les tests verifient
    /// les textes francais mot pour mot, et ne doivent pas dependre de la
    /// langue de la machine qui les lance.
    private static func initiale() -> Langue {
        if NSClassFromString("XCTestCase") != nil { return .francais }
        return resolue(reglage: UserDefaults.standard.string(forKey: cle))
    }

    /// Nom de la langue, dans sa propre langue (comme dans macOS).
    public var nom: String {
        switch self {
        case .francais: return "Français"
        case .anglais: return "English"
        }
    }

    /// Ecrit un nombre deja formate avec le separateur decimal de la langue :
    /// `ByteCountFormatter` et `String(format:)` suivent la langue du
    /// systeme, pas celle choisie dans l'app.
    public func decimal(_ texte: String) -> String {
        switch self {
        case .francais: return texte.replacingOccurrences(of: ".", with: ",")
        case .anglais: return texte.replacingOccurrences(of: ",", with: ".")
        }
    }
}

/// Le texte de la langue en vigueur. Le francais d'abord, tel qu'il etait.
public func tr(_ francais: String, _ anglais: String) -> String {
    Langue.courante == .anglais ? anglais : francais
}

/// Taille en octets, au format des fichiers du Finder, avec le separateur
/// decimal de la langue en vigueur (« 81,72 GB » / « 81.72 GB »).
public func texteOctets(_ octets: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    return Langue.courante.decimal(f.string(fromByteCount: octets))
}
