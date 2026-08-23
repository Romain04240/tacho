import SwiftUI
import ServiceManagement

/// Réglages (§11). Peu d'options : chaque réglage est une décision qu'on
/// reporte sur l'utilisateur, et Tacho a des valeurs par défaut défendables.
struct SettingsSheet: View {

    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var anonymise = Settings.anonymiseExports
    @State private var protect = Settings.protectExports
    @State private var retention = Settings.retentionDays
    @State private var batteryInterval = Settings.batteryInterval
    @State private var registrationError: String?
    @State private var language = LanguageSetting.selected
    @State private var animateIcon = Settings.animateStatusIcon
    @State private var showsLoad = Settings.showsLoadInMenuBar
    @State private var askedToRelaunch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Réglages")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Terminé") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Metrics.gutter)

            Divider()

            ScrollViewReader { scroll in
            Form {
                Section {
                    Toggle(isOn: $launchAtLogin) {
                        Text("Lancer Tacho à l'ouverture de session")
                        Text("Sans cela, il n'y a pas de collecte quand vous n'avez pas lancé l'app — et donc rien à consulter après coup.")
                    }
                    .onChange(of: launchAtLogin) { _, enabled in register(enabled) }

                    if let registrationError {
                        Label(registrationError, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Démarrage")
                }

                Section {
                    Picker(selection: $language) {
                        Text("Langue du système").tag(String?.none)
                        Divider()
                        ForEach(LanguageSetting.available, id: \.self) { code in
                            // Chaque langue écrite dans sa propre langue : on
                            // ne cherche pas « Spanish » quand on lit
                            // l'espagnol.
                            Text(LanguageSetting.name(for: code)).tag(String?.some(code))
                        }
                    } label: {
                        Text("Langue de l'interface")
                        Text("Le changement prend effet au lancement suivant. Ce réglage est le même que celui de Réglages Système › Langue et région › Apps.")
                    }
                    .onChange(of: language) { _, code in
                        LanguageSetting.apply(code)
                        askedToRelaunch = true
                    }

                    Toggle(isOn: $animateIcon) {
                        Text("Faire tourner l'icône au rythme de la charge")
                        Text("Le disque tourne d'autant plus vite que la machine travaille — la seule information que Tacho donne en permanence sans qu'on ouvre quoi que ce soit. La cadence est plafonnée, et réduite sur batterie.")
                    }
                    .onChange(of: animateIcon) { _, value in
                        Settings.animateStatusIcon = value
                        model.statusItem?.refreshPresentation()
                    }

                    Toggle(isOn: $showsLoad) {
                        Text("Afficher le pourcentage à côté de l'icône")
                        Text("Le disque dit qu'il se passe quelque chose ; le chiffre dit combien. La barre de menus étant une place rare, il est éteint par défaut.")
                    }
                    .onChange(of: showsLoad) { _, value in
                        Settings.showsLoadInMenuBar = value
                        model.statusItem?.refreshPresentation()
                    }

                    LabeledContent {
                        Button("Revoir la présentation") {
                            dismiss()
                            model.onboarding.start(historyIsOpen: model.showsHistory)
                        }
                    } label: {
                        Text("Présentation de la fenêtre")
                        Text("Éclaire chaque zone à tour de rôle et explique à quoi elle sert. Se lance d'elle-même au premier démarrage.")
                    }
                } header: {
                    Text("Affichage")
                }

                Section {
                    Picker(selection: $retention) {
                        Text("30 jours").tag(30)
                        Text("90 jours").tag(90)
                        Text("180 jours").tag(180)
                        Text("1 an").tag(365)
                    } label: {
                        Text("Conserver les données")
                        Text("Au-delà, les relevés sont supprimés. Les données de plus de 24 h sont déjà condensées à la minute, celles de plus de 7 jours aux 5 minutes.")
                    }
                    .onChange(of: retention) { _, value in
                        Settings.retentionDays = value
                        applyRecorderConfiguration()
                    }

                    Picker(selection: $batteryInterval) {
                        Text("5 s (identique au secteur)").tag(5)
                        Text("15 s").tag(15)
                        Text("30 s").tag(30)
                        Text("1 min").tag(60)
                    } label: {
                        Text("Cadence sur batterie")
                        Text("Relever moins souvent sur batterie allonge l'autonomie sans changer grand-chose à une analyse rétrospective.")
                    }
                    .onChange(of: batteryInterval) { _, value in
                        Settings.batteryInterval = value
                        applyRecorderConfiguration()
                    }

                    if let coverage = model.coverage {
                        LabeledContent("Base de données") {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Formatters.size(coverage.byteSize))
                                    .font(.system(size: 11, design: .monospaced))
                                Button("Afficher dans le Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([model.store.url])
                                }
                                .buttonStyle(.link)
                                .font(.system(size: 10))
                            }
                        }
                    }
                } header: {
                    Text("Collecte et rétention")
                }

                Section {
                    Toggle(isOn: $anonymise) {
                        Text("Anonymiser les rapports exportés")
                        Text("Remplace les noms des applications tierces par des identifiants génériques. Les composants du système conservent leur nom. Recommandé dès qu'un rapport quitte cette machine.")
                    }
                    .onChange(of: anonymise) { _, value in Settings.anonymiseExports = value }

                    Toggle(isOn: $protect) {
                        Text("Protéger les rapports par un mot de passe")
                        Text("Le PDF sera chiffré et demandera un mot de passe à l'ouverture. Communiquez-le par un autre canal que le message qui porte le rapport.")
                    }
                    .onChange(of: protect) { _, value in Settings.protectExports = value }
                } header: {
                    Text("Export")
                }

                TierTwoSection(model: model)
                    .id(AppModel.SettingsFocus.powerTier)
            }
            .formStyle(.grouped)
            // Arriver depuis la pastille du palier doit mener **à** la section
            // du palier, pas en haut d'une feuille qu'il faut ensuite fouiller.
            .onAppear {
                guard let focus = model.settingsFocus else { return }
                model.settingsFocus = nil
                withAnimation(.snappy(duration: 0.25)) {
                    scroll.scrollTo(focus, anchor: .top)
                }
            }
            }
            .alert("Redémarrer Tacho pour changer de langue ?",
                   isPresented: $askedToRelaunch) {
                Button("Redémarrer maintenant") {
                    LanguageSetting.relaunch { model.recorder.stop() }
                }
                Button("Plus tard", role: .cancel) { }
            } message: {
                Text("Les textes sont résolus au lancement : l'app doit repartir pour s'afficher dans la nouvelle langue. La collecte reprend aussitôt, et rien n'est perdu.")
            }
        }
        // L'explication du palier 2 (§11) est longue par nécessité :
        // la feuille doit pouvoir en montrer l'essentiel sans défilement.
        .frame(width: 540, height: 680)
    }

    /// `SMAppService.mainApp` — et non `.agent`, qui sert à enregistrer un
    /// *autre* binaire livré dans le paquet.
    private func register(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            registrationError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            registrationError = String(localized: "macOS a refusé l'enregistrement : \(error.localizedDescription)")
        }
    }

    private func applyRecorderConfiguration() {
        var configuration = Recorder.Configuration()
        configuration.intervalOnBattery = TimeInterval(Settings.batteryInterval)
        configuration.retentionDays = Settings.retentionDays
        model.recorder.update(configuration)
    }
}


/// L'écran d'explication du palier 2 (§11).
///
/// « Écran d'explication clair **avant** toute demande » : ce que le démon
/// fait, ce qu'il ne fait pas, le lien vers le code, et seulement ensuite le
/// bouton. On demande à quelqu'un d'installer un composant qui tourne en root ;
/// la moindre des choses est de lui dire exactement quoi, avant de déclencher
/// une authentification.
private struct TierTwoSection: View {

    @Bindable var model: AppModel
    @State private var registration = HelperClient.registrationStatus
    @State private var failure: String?
    @State private var askedToRelaunch = false

    private var isInstalled: Bool { registration == .enabled || registration == .requiresApproval }

    var body: some View {
        Section {
            LabeledContent(String(localized: "Palier actif")) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.tierTwoAvailable ? Palette.rising : Palette.rest)
                        .frame(width: 7, height: 7)
                    Text(statusLabel).font(.system(size: 11))
                }
            }

            if !isInstalled {
                explanation
                if HelperContract.isDeveloperIDSigned {
                    Button(String(localized: "Installer le composant de mesure…")) { install() }
                        .controlSize(.large)
                } else {
                    // macOS rendrait « Codesigning failure loading plist,
                    // code -67056 », ce qui n'apprend rien à personne. Le dire
                    // ici évite de demander un mot de passe pour une opération
                    // qui ne peut pas aboutir.
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cette copie de Tacho ne peut pas installer le composant.")
                            Text("macOS n'accepte un composant privilégié que d'une application signée « Developer ID ». Celle-ci est une version de développement. Utilisez la version installée dans Applications.")
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.system(size: 11))
                }
            } else if registration == .requiresApproval {
                Label {
                    Text("macOS attend votre autorisation. Ouvrez les Réglages Système, section « Ouverture », et activez Tacho.")
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                }
                .font(.system(size: 11))
                Button(String(localized: "Ouvrir les Réglages Système")) {
                    HelperClient.openSystemSettings()
                }
            }

            if model.tierTwoAvailable {
                Label {
                    Text("Le composant répond. Les watts et l'énergie par processus sont enregistrés.")
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            } else if case .failed(let reason) = model.tierTwo, isInstalled {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            // L'échec d'une tentative passée ne doit pas rester affiché à côté
            // d'un composant qui fonctionne : c'était le cas, et ça donnait un
            // écran qui se contredisait lui-même.
            if let failure, !model.tierTwoAvailable {
                Label(failure, systemImage: "xmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if isInstalled {
                Button(String(localized: "Désinstaller le composant"), role: .destructive) {
                    uninstall()
                }
            }
        } header: {
            Text("Mesure de la puissance")
        } footer: {
            if !isInstalled {
                Text("Sans ce composant, Tacho mesure tout le reste : charge, mémoire, disque, réseau, état thermique et responsables. Seuls les watts et l'énergie par processus manquent.")
                    .font(.system(size: 10.5))
            }
        }
        .alert("Redémarrer Tacho pour activer le palier 2 ?",
               isPresented: $askedToRelaunch) {
            Button("Redémarrer maintenant") { AppRelaunch.now { model.recorder.stop() } }
            Button("Plus tard", role: .cancel) { }
        } message: {
            Text("Le composant est installé. Tacho établit la connexion privilégiée à son ouverture : il doit repartir pour s'en servir. La collecte reprend aussitôt, et rien n'est perdu.")
        }
        .task { refresh() }
        // L'état de l'enregistrement change hors de l'app — dans les Réglages
        // Système. Le relire à chaque bascule du palier évite un écran figé sur
        // une réalité périmée, qui invitait à réinstaller un composant déjà
        // installé : d'où le « Operation not permitted ».
        .onChange(of: model.tierTwo) { _, _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private var statusLabel: String {
        switch model.tierTwo {
        case .active:          String(localized: "Palier 2 — watts et énergie par processus")
        case .requiresApproval: String(localized: "En attente de votre autorisation")
        case .failed:          String(localized: "Palier 1 — le composant ne répond pas")
        case .notInstalled:    String(localized: "Palier 1 — sans privilège")
        }
    }

    @ViewBuilder private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ce que le composant ajoute")
                .font(.system(size: 11, weight: .semibold))
            Text("La puissance réellement consommée, en watts, et surtout l'énergie dépensée **par processus** — la seule mesure où macOS attribue une consommation à une application plutôt que de la laisser déduire de son temps processeur.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Ce qu'il fait, exactement")
                .font(.system(size: 11, weight: .semibold))
            bullet("Il lance une fois la commande powermetrics d'Apple, déjà présente sur votre Mac, et en lit le flux.")
            bullet("Il garde le dernier relevé en mémoire.")
            bullet("Il répond à Tacho, et uniquement à Tacho : la connexion vérifie la signature du demandeur.")

            Text("Ce qu'il ne fait pas")
                .font(.system(size: 11, weight: .semibold))
            bullet("Aucun accès au réseau.")
            bullet("Aucune télémétrie, aucune statistique envoyée où que ce soit.")
            bullet("Aucune lecture du contenu de vos fichiers.")
            bullet("Aucune écriture sur le disque, aucune base de données.")

            Text("Il tourne avec les droits administrateur, parce que powermetrics l'exige. C'est pourquoi son code est publié : il tient en deux fichiers et se relit en dix minutes.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Link(String(localized: "Lire le code du composant sur GitHub"),
                 destination: URL(string: "https://github.com/blanc-conseil/tacho/tree/main/Helper")!)
                .font(.system(size: 11))

            Text("macOS vous demandera votre mot de passe, puis une activation dans les Réglages Système. Ces deux étapes sont imposées par le système ; Tacho ne peut pas les contourner.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("·").foregroundStyle(.tertiary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private func refresh() {
        registration = HelperClient.registrationStatus
        model.refreshTierTwo()
        if model.tierTwoAvailable { failure = nil }
    }

    private func install() {
        failure = nil
        do {
            try HelperClient.install()
            refresh()
            if registration == .requiresApproval { HelperClient.openSystemSettings() }
            // La connexion privilégiée s'établit à l'ouverture de l'app :
            // celle qui tourne n'a jamais vu le composant, et resterait au
            // palier 1 jusqu'au prochain lancement — en donnant l'impression
            // que le mot de passe n'a servi à rien.
            askedToRelaunch = true
        } catch {
            failure = String(localized: "macOS a refusé l'installation : \(error.localizedDescription)")
        }
    }

    /// §11 : « Prévoir une désinstallation propre et documentée. »
    private func uninstall() {
        failure = nil
        do {
            try HelperClient.uninstall()
            refresh()
            model.refreshTierTwo()
        } catch {
            failure = String(localized: "Désinstallation impossible : \(error.localizedDescription)")
        }
    }
}
