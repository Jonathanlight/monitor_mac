import Foundation

/// Analyse de la sortie des outils. Un `nil` veut dire "sortie non comprise",
/// jamais "zero octet" : une mesure ratee ne doit pas passer pour une mesure vide.
public enum SortiesOutils {

    /// Dossiers de simulateurs indisponibles (parent de `dataPath`), gardes
    /// seulement s'ils vivent sous `racine`.
    public static func dossiersSimulateurs(json: Data, racine: URL) -> [URL] {
        guard let objet = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let groupes = objet["devices"] as? [String: Any] else { return [] }
        let prefixe = CheminsEspaceDisque.normalise(racine) + "/"
        var resultat: [URL] = []
        for cle in groupes.keys.sorted() {
            guard let liste = groupes[cle] as? [[String: Any]] else { continue }
            for appareil in liste {
                guard let chemin = appareil["dataPath"] as? String, !chemin.isEmpty else { continue }
                let dossier = URL(fileURLWithPath: chemin).deletingLastPathComponent()
                if CheminsEspaceDisque.normalise(dossier).hasPrefix(prefixe) {
                    resultat.append(dossier)
                }
            }
        }
        return resultat
    }

    /// Somme du recuperable hors volumes (qui contiennent des donnees).
    public static func recuperableDocker(df: String) -> Int64? {
        var total: Int64 = 0
        var lu = false
        for ligne in df.split(whereSeparator: \.isNewline) {
            let colonnes = ligne.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard colonnes.count == 2 else { continue }
            if colonnes[0].trimmingCharacters(in: .whitespaces) == "Local Volumes" { continue }
            guard let premier = colonnes[1].split(separator: " ").first,
                  let octets = taille(String(premier), base: 1000) else { continue }
            total += octets
            lu = true
        }
        return lu ? total : nil
    }

    public static func rendParDocker(prune: String) -> Int64? {
        let marque = "Total reclaimed space:"
        for ligne in prune.split(whereSeparator: \.isNewline) {
            guard let r = ligne.range(of: marque) else { continue }
            let reste = ligne[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return taille(reste, base: 1000)
        }
        return nil
    }

    /// Brew n'imprime rien quand il n'y a rien a nettoyer : vide vaut 0.
    public static func recuperableBrew(aBlanc: String) -> Int64? {
        if aBlanc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return 0 }
        let marque = "free approximately "
        for ligne in aBlanc.split(whereSeparator: \.isNewline) {
            guard let r = ligne.range(of: marque) else { continue }
            let reste = ligne[r.upperBound...]
            guard let mot = reste.split(separator: " ").first else { continue }
            return taille(String(mot), base: 1024)
        }
        return nil
    }

    /// "12.5GB", "512MB", "0B", "1.2kB" -> octets. Unite obligatoire.
    static func taille(_ texte: String, base: Double) -> Int64? {
        let t = texte.trimmingCharacters(in: .whitespaces)
        guard let finNombre = t.firstIndex(where: { !($0.isNumber || $0 == ".") }),
              finNombre > t.startIndex,
              let valeur = Double(t[t.startIndex..<finNombre]) else { return nil }
        let puissance: Double
        switch t[finNombre...].lowercased() {
        case "b": puissance = 0
        case "kb": puissance = 1
        case "mb": puissance = 2
        case "gb": puissance = 3
        case "tb": puissance = 4
        default: return nil
        }
        return Int64((valeur * pow(base, puissance)).rounded())
    }
}
