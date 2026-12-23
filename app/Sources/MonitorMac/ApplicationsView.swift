import AppKit
import MonitorApp
import SwiftUI

/// Onglet Applications : la liste des apps installees a gauche (par taille),
/// le detail de l'app choisie a droite (traces, cases, tailles, bouton).
///
/// Tout va a la Corbeille ; la confirmation le dit, avec le mot de passe des
/// elements systeme et les services actifs jusqu'au redemarrage. Le bilan
/// remplace le bouton apres l'action ; « desinstallee » n'apparait que si le
/// bilan est complet.
struct ApplicationsView: View {
    @ObservedObject var modele: DesinstallationModele
    /// Premiere apparition seulement : changer d'onglet ne relance pas l'inventaire.
    @State private var aCharge = false
    @State private var filtre = ""
    @State private var confirmer = false

    var body: some View {
        HStack(spacing: 0) {
            colonneListe
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 360)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .task {
            guard !aCharge else { return }
            aCharge = true
            await modele.charger()
        }
    }

    // MARK: - Liste

    private var colonneListe: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Rechercher par nom", text: $filtre)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await modele.charger() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Relire la liste des applications")
                .disabled(modele.enCours)
            }
            .padding(.horizontal, 8)
            List(selection: Binding(
                get: { modele.selection },
                set: { id in
                    guard let id else { return }
                    Task { await modele.choisir(id) }
                }
            )) {
                ForEach(modele.applicationsAffichees(filtre: filtre)) { app in
                    LigneApplication(app: app, taille: modele.tailles[app.id],
                                     afficherChemin: modele.aPlusieursCopies(app))
                        .tag(app.id)
                }
            }
            // Le fond du theme, pas celui, opaque, de la liste systeme (spec §5.8).
            .scrollContentBackground(.hidden)
            .disabled(modele.enCours)
            if modele.chargementEnCours && modele.applications.isEmpty {
                ProgressView("Lecture des applications…")
                    .frame(maxWidth: .infinity)
                    .padding(.bottom)
            }
        }
        .padding(.vertical)
    }

    private struct LigneApplication: View {
        let app: ApplicationInstallee
        let taille: MesureOccupe?
        let afficherChemin: Bool

        var body: some View {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.nom).lineLimit(1)
                    if app.identifiant == nil {
                        Text("identifiant illisible").font(.caption).foregroundStyle(.secondary)
                    } else if let version = app.version {
                        Text(version).font(.caption).foregroundStyle(.secondary)
                    }
                    if afficherChemin {
                        Text(app.url.deletingLastPathComponent().path)
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                TexteTaille(mesure: taille)
            }
            .opacity(app.identifiant == nil ? 0.45 : 1)
        }
    }

    // MARK: - Detail

    @ViewBuilder private var detail: some View {
        if let id = modele.selection, let app = modele.applications.first(where: { $0.id == id }) {
            detailApplication(app)
        } else if let issue = modele.issue, let app = modele.appDeIssue {
            // L'app a quitte la liste : son bilan reste affiche.
            ScrollView {
                VueIssue(issue: issue, nom: app.nom, fermer: { modele.fermerIssue() })
                    .padding()
            }
        } else {
            Text("Choisissez une application.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailApplication(_ app: ApplicationInstallee) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            enteteApplication(app)
                .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if modele.rechercheEnCours {
                        ProgressView("Recherche des traces…")
                    } else if let recherche = modele.recherche {
                        contenuRecherche(recherche)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            Divider()
            piedApplication(app)
                .padding()
        }
        .confirmationDialog(
            DesinstallationModele.titreConfirmation(nom: app.nom),
            isPresented: $confirmer,
            titleVisibility: .visible
        ) {
            Button("Désinstaller", role: .destructive) {
                Task { await modele.desinstaller() }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(DesinstallationModele.texteConfirmation(
                nombre: modele.tracesCochees.count + 1,
                taille: formaterTaille(modele.tailleCochee),
                complete: modele.tailleCocheeComplete,
                cheminsSysteme: modele.cheminsSystemeCoches))
        }
    }

    private func enteteApplication(_ app: ApplicationInstallee) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.nom).font(.title3)
                Text([app.version, app.identifiant ?? "identifiant illisible"]
                        .compactMap { $0 }.joined(separator: " — "))
                    .font(.caption).foregroundStyle(.secondary)
                Text(app.url.path)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            TexteTaille(mesure: modele.tailles[app.id])
        }
    }

    @ViewBuilder private func contenuRecherche(_ recherche: ResultatRecherche) -> some View {
        if recherche.autreCopieInstallee {
            Label("Une autre copie de cette app reste installée ; ses réglages sont partagés. "
                  + "Aucune trace n'est cochée.", systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
        let compte = recherche.traces.filter { $0.portee == .compte }
        let systeme = recherche.traces.filter { $0.portee == .systeme }
        if recherche.traces.isEmpty {
            Text("Aucune trace trouvée : seule l'application ira à la Corbeille.")
                .foregroundStyle(.secondary)
        }
        if !compte.isEmpty { section("Votre compte", traces: compte) }
        if !systeme.isEmpty { section("Système", traces: systeme) }
        if !recherche.illisibles.isEmpty { sectionIllisibles(recherche.illisibles) }
    }

    private func section(_ titre: String, traces: [Trace]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(titre).font(.headline)
            ForEach(traces) { trace in
                LigneTrace(trace: trace, taille: modele.taillesTraces[trace.id],
                           cochee: Binding(
                               get: { modele.cochees.contains(trace.id) },
                               set: { if $0 { modele.cochees.insert(trace.id) } else { modele.cochees.remove(trace.id) } }))
                    .disabled(modele.enCours)
            }
        }
    }

    private struct LigneTrace: View {
        let trace: Trace
        let taille: MesureOccupe?
        @Binding var cochee: Bool

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("", isOn: $cochee).labelsHidden()
                    .accessibilityLabel("Mettre à la Corbeille \(cheminRelatif)")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(cheminRelatif)
                            .lineLimit(1).truncationMode(.middle)
                            .help(trace.url.path)
                        if trace.estService { Etiquette(texte: "service", couleur: .purple) }
                        if trace.estLien { Etiquette(texte: "lien", couleur: .gray) }
                    }
                    if case .aVerifier(let raison) = trace.confiance {
                        Text("À vérifier : \(raison)").font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                TexteTaille(mesure: taille)
            }
        }

        private var cheminRelatif: String {
            let prefixe = trace.portee == .compte ? "~/" : "/"
            return prefixe + trace.emplacement + "/" + trace.url.lastPathComponent
        }
    }

    private func sectionIllisibles(_ illisibles: [EmplacementIllisible]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(illisibles.count > 1 ? "Emplacements illisibles" : "Emplacement illisible")
                .font(.headline)
            Text("Des traces peuvent s'y trouver sans être listées.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(illisibles, id: \.chemin) { e in
                HStack(spacing: 6) {
                    Text(e.chemin).lineLimit(1).truncationMode(.middle)
                    Text(e.accesRefuse ? "accès refusé par macOS" : "lien non suivi")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if illisibles.contains(where: \.accesRefuse) {
                Button("Accès complet au disque…") {
                    if let url = EspaceDisqueView.reglagesAccesComplet { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    @ViewBuilder private func piedApplication(_ app: ApplicationInstallee) -> some View {
        if modele.enCours {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Désinstallation en cours…").foregroundStyle(.secondary)
            }
        } else if let issue = modele.issue, modele.appDeIssue?.id == app.id {
            VueIssue(issue: issue, nom: app.nom, fermer: { modele.fermerIssue() })
        } else {
            HStack(spacing: 12) {
                Button("Désinstaller…") { confirmer = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!modele.pretPourDesinstaller)
                if app.identifiant == nil {
                    Text("identifiant illisible").font(.caption).foregroundStyle(.secondary)
                } else if modele.recherche != nil {
                    let n = modele.tracesCochees.count + 1
                    Text("\(n) \(n > 1 ? "éléments" : "élément"), "
                         + (modele.tailleCocheeComplete ? "" : "au moins ")
                         + formaterTaille(modele.tailleCochee))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Bilan

    private struct VueIssue: View {
        let issue: IssueDesinstallation
        let nom: String
        let fermer: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(DesinstallationModele.titre(issue: issue, nom: nom)).font(.headline)
                switch issue {
                case .arretRefuse(let message):
                    Text(message).foregroundStyle(.orange)
                    Text("Rien n'a été déplacé.").font(.caption).foregroundStyle(.secondary)
                case .bilan(let bilan):
                    Text(bilan.message)
                    if !bilan.echecs.isEmpty {
                        Text(bilan.echecs.count > 1 ? "Échecs" : "Échec").font(.subheadline).padding(.top, 4)
                        ForEach(bilan.echecs, id: \.chemin) { echec in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(echec.chemin).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled)
                                Text(echec.raison).font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                Button("OK", action: fermer).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Taille d'une mesure ; jamais 0 pour une mesure manquante.
private struct TexteTaille: View {
    let mesure: MesureOccupe?

    var body: some View {
        switch mesure {
        case nil:
            ProgressView().controlSize(.small)
        case .octets(let n)?:
            Text(formaterTaille(n)).monospacedDigit().foregroundStyle(.secondary)
        case .absent?:
            Text("absent").font(.caption).foregroundStyle(.secondary)
        case .accesRefuse?:
            Text("accès refusé").font(.caption).foregroundStyle(.orange)
        case .illisible?:
            Text("taille inconnue").font(.caption).foregroundStyle(.orange)
        }
    }
}

private struct Etiquette: View {
    let texte: String
    let couleur: Color

    var body: some View {
        Text(texte)
            .font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(couleur.opacity(0.2), in: Capsule())
    }
}

private func formaterTaille(_ octets: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false
    return f.string(fromByteCount: octets)
}
