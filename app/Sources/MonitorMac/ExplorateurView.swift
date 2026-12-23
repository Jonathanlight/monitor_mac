import AppKit
import MonitorApp
import SwiftUI

/// Onglet Explorateur : le contenu du dossier personnel, par taille.
///
/// Une taille `minimum` s'affiche « ≥ X », jamais comme exacte ; un dossier refuse
/// ne montre jamais 0. La Corbeille est la seule suppression, et chaque
/// confirmation rappelle que l'espace n'est libere qu'en la videant.
struct ExplorateurView: View {
    @ObservedObject var modele: ExplorateurModele
    let ouvrirEspaceDisque: () -> Void
    @State private var selection: String?
    @State private var aJeter: Noeud?
    /// Titre garde a part : `aJeter` repasse a nil au rejet, le titre ne doit pas clignoter.
    @State private var titreDialogue = ""
    @State private var feuilleNodeModules = false

    var body: some View {
        Group {
            if modele.phase == .accueil {
                accueil
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    entete
                    liste
                    Divider()
                    barreActions
                }
                .padding(.vertical)
            }
        }
        .confirmationDialog(
            titreDialogue,
            isPresented: Binding(get: { aJeter != nil }, set: { if !$0 { aJeter = nil } }),
            titleVisibility: .visible,
            presenting: aJeter
        ) { noeud in
            Button("Mettre à la Corbeille", role: .destructive) {
                let id = noeud.id
                Task {
                    await modele.jeter(id)
                    // Retire de l'arbre : la selection ne doit pas rester sur une ligne disparue.
                    if modele.courant?.enfants.contains(where: { $0.id == id }) != true { selection = nil }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("L'espace ne sera libéré qu'en vidant la Corbeille.")
        }
        .onChange(of: modele.courant?.id) { _ in selection = nil }
        .sheet(isPresented: $feuilleNodeModules) {
            NodeModulesSheet(modele: modele) { feuilleNodeModules = false }
        }
    }

    // MARK: - Accueil

    private var accueil: some View {
        VStack(spacing: 12) {
            Text("Explorateur de disque").font(.title2)
            Text("Le parcours de votre dossier personnel peut durer plusieurs minutes. "
                 + "macOS peut vous demander l'accès au Bureau, aux Documents et aux Téléchargements, "
                 + "ou aux données d'autres apps.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 480)
            Button("Analyser mon dossier personnel") { modele.analyser() }
                .buttonStyle(.borderedProminent)
            Button("Accès complet au disque…") {
                if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - En-tete

    private var entete: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                filAriane
                Spacer()
                if case .enCours = modele.phase {
                    Button("Arrêter") { modele.arreter() }
                } else {
                    Button("Analyser à nouveau") { modele.analyser() }
                }
                if boutonNodeModulesActif {
                    Button(AffichageTaille.libelleNodeModules(nombre: modele.nodeModules.count,
                                                              octets: modele.totalNodeModulesJetables,
                                                              complets: modele.nodeModules.filter(\.complet).count)) {
                        feuilleNodeModules = true
                    }
                }
            }
            switch modele.phase {
            case let .enCours(termines, total, dossier):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(termines)/\(total) · \(dossier)")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            case .arrete:
                Text("Analyse interrompue : les tailles affichées sont partielles.")
                    .font(.caption).foregroundStyle(.orange)
            default:
                EmptyView()
            }
        }
        .padding(.horizontal)
    }

    private var boutonNodeModulesActif: Bool {
        guard !modele.nodeModules.isEmpty else { return false }
        return modele.phase == .termine || modele.phase == .arrete
    }

    private var filAriane: some View {
        HStack(spacing: 4) {
            Button("~") { modele.remonter(a: -1) }.buttonStyle(.link)
            ForEach(Array(nomsChemin.enumerated()), id: \.offset) { index, nom in
                Text("›").foregroundStyle(.secondary)
                if index == nomsChemin.count - 1 {
                    Text(nom).fontWeight(.semibold)
                } else {
                    Button(nom) { modele.remonter(a: index) }.buttonStyle(.link)
                }
            }
        }
    }

    /// Noms des dossiers du chemin courant, resolus depuis la racine.
    private var nomsChemin: [String] {
        var noms: [String] = []
        var noeud = modele.racine
        for id in modele.chemin {
            guard let enfant = noeud?.enfants.first(where: { $0.id == id }) else { break }
            noms.append(enfant.nom)
            noeud = enfant
        }
        return noms
    }

    // MARK: - Liste

    @ViewBuilder private var liste: some View {
        if let courant = modele.courant {
            let plusGros = courant.enfants.map(\.taille).max() ?? 0
            List(selection: $selection) {
                ForEach(courant.enfants) { noeud in
                    VStack(alignment: .leading, spacing: 2) {
                        LigneNoeud(noeud: noeud, plusGros: plusGros,
                                   ouvrir: { modele.ouvrir(noeud.id) })
                        if let reco = modele.reconnaissance(pour: noeud) {
                            (Text(reco.etiquette).bold() + Text(" — " + reco.explication))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let message = modele.messages[noeud.id] {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(noeud.id)
                }
                if let message = modele.messages[courant.id] {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            // Le fond du theme, pas celui, opaque, de la liste systeme (spec §5.8).
            .scrollContentBackground(.hidden)
        } else {
            Spacer()
        }
    }

    // MARK: - Actions

    private var noeudSelectionne: Noeud? {
        guard let selection else { return nil }
        return modele.courant?.enfants.first { $0.id == selection }
    }

    private var barreActions: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let noeud = noeudSelectionne {
                let action = modele.action(pour: noeud)
                Button("Afficher dans le Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([noeud.url])
                }
                switch action {
                case .corbeille:
                    Button("Mettre à la Corbeille") {
                        let detail = AffichageTaille.estNonMesure(noeud) ? "taille inconnue" : AffichageTaille.texte(pour: noeud)
                        titreDialogue = "Mettre « \(noeud.nom) » (\(detail)) à la Corbeille ?"
                        aJeter = noeud
                    }
                case .gereParCatalogue:
                    Text("Géré dans Espace disque").foregroundStyle(.secondary)
                    Button("Ouvrir Espace disque") { ouvrirEspaceDisque() }
                case .afficherSeulement(let raison):
                    Button("Mettre à la Corbeille") {}.disabled(true)
                    Text(raison.explication).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Sélectionnez un élément.").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal)
    }
}

private struct LigneNoeud: View {
    let noeud: Noeud
    let plusGros: Int64
    let ouvrir: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icone).foregroundStyle(.secondary).frame(width: 18)
            Text(noeud.nom).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 140, alignment: .leading)
            barre.frame(width: 140, height: 8)
            taille.frame(minWidth: 170, alignment: .trailing)
            Spacer(minLength: 0)
            if noeud.estNavigable {
                Button(action: ouvrir) { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if noeud.estNavigable { ouvrir() } }
    }

    private var icone: String {
        switch noeud.genre {
        case .dossier: return "folder"
        case .paquet: return "shippingbox"
        case .fichier: return "doc"
        case .autres: return "ellipsis.circle"
        case .nuage: return "icloud"
        }
    }

    @ViewBuilder private var barre: some View {
        if plusGros > 0, noeud.taille > 0 {
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.6))
                    .frame(width: max(2, geo.size.width * CGFloat(noeud.taille) / CGFloat(plusGros)))
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var taille: some View {
        if noeud.etat == .enCours {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Mesure en cours…").font(.caption).foregroundStyle(.secondary)
            }
        } else if noeud.genre == .nuage {
            Text("Stockage en ligne — non analysé").font(.caption).foregroundStyle(.secondary)
        } else if noeud.etat == .accesRefuse {
            Text("Accès refusé par macOS").font(.caption).foregroundStyle(.orange)
        } else if noeud.etat == .illisible {
            Text("Taille inconnue").font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                Text(AffichageTaille.texte(pour: noeud)).monospacedDigit()
                if noeud.etat == .incomplet, !AffichageTaille.estNonMesure(noeud) {
                    Text("incomplet").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}

/// Feuille des `node_modules` releves : dependances de projets, jetables a la Corbeille.
private struct NodeModulesSheet: View {
    @ObservedObject var modele: ExplorateurModele
    let fermer: () -> Void
    @State private var enCours = false
    @State private var demande: Demande?
    /// Titre garde a part : `demande` repasse a nil au rejet, le titre ne doit pas clignoter.
    @State private var titreDialogue = ""

    private enum Demande: Equatable {
        case un(DossierNodeModules)
        case tout
    }

    private var nbCompletes: Int { modele.nodeModules.filter(\.complet).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("node_modules").font(.title2)
            Text("Dépendances de vos projets, retéléchargées par npm install (ou yarn, pnpm, bun). "
                 + "Les node_modules des outils installés ne sont pas listés.")
                .font(.callout).foregroundStyle(.secondary)
            List(modele.nodeModules) { dossier in
                HStack(spacing: 8) {
                    Text(AffichageTaille.cheminProjet(id: dossier.id, racineId: modele.racine?.id))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(AffichageTaille.texte(pour: dossier)).monospacedDigit()
                    Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([dossier.url]) }
                    Button("Mettre à la Corbeille") {
                        titreDialogue = "Mettre ce node_modules (\(AffichageTaille.texte(pour: dossier))) à la Corbeille ?"
                        demande = .un(dossier)
                    }
                    .disabled(enCours)
                }
            }
            .scrollContentBackground(.hidden)
            .frame(minHeight: 200)
            if let message = modele.messageNodeModules {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if enCours { ProgressView().controlSize(.small) }
                Button("Tout mettre à la Corbeille") {
                    titreDialogue = AffichageTaille.titreTout(nombre: nbCompletes,
                                                              octets: modele.totalNodeModulesJetables)
                    demande = .tout
                }
                    .disabled(enCours || nbCompletes == 0)
                Spacer()
                Button("Fermer", action: fermer).keyboardShortcut(.cancelAction)
                    .disabled(enCours)
            }
        }
        .padding()
        .frame(minWidth: 560, minHeight: 380)
        .interactiveDismissDisabled(enCours)
        .confirmationDialog(
            titreDialogue,
            isPresented: Binding(get: { demande != nil }, set: { if !$0 { demande = nil } }),
            titleVisibility: .visible,
            presenting: demande
        ) { demande in
            Button(demande == .tout ? "Tout mettre à la Corbeille" : "Mettre à la Corbeille", role: .destructive) {
                enCours = true
                Task {
                    switch demande {
                    case .un(let dossier): await modele.jeterNodeModules(dossier.id)
                    case .tout: await modele.jeterTousNodeModules()
                    }
                    enCours = false
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("L'espace ne sera libéré qu'en vidant la Corbeille.")
        }
    }
}
