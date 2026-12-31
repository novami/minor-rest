import AppKit
import MinorUpdater
import SwiftUI

/// Záložka Aktualizace, stejná ve všech aplikacích Minor.
struct UpdatesSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            UpdatesSection(updater: model.updater, labels: .init(
                title: t("updates.section"),
                automatic: t("updates.automatic"),
                currentVersion: t("updates.currentVersion"),
                lastCheck: t("updates.lastCheck"),
                checkFailed: t("updates.checkFailed"),
                never: t("updates.never"),
                checkNow: t("updates.checkNow"),
                available: { version in MainActor.assumeIsolated { t("updates.available", ["version": version]) } },
                readOnlyLocation: t("updates.readOnlyLocation"),
                ready: { version in MainActor.assumeIsolated { t("updates.ready", ["version": version]) } },
                downloading: t("updates.downloading"),
                installing: t("updates.installing"),
                restartNeeded: t("updates.restartNeeded"),
                translocated: t("updates.translocated"),
                removeQuarantine: t("updates.removeQuarantine"),
                reason: { reason in MainActor.assumeIsolated { updateErrorText(reason) } }
            ))
        }
        .formStyle(.grouped)
    }
}

/// Záložky okna Nastavení (kap. 9); změny se projeví ihned.
struct GeneralSettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = model.settings
        Form {
            Picker(t("settings.language"), selection: $store.value.general.language) {
                Text(t("settings.language.auto")).tag("auto")
                Text("Čeština").tag("cs")
                Text("English").tag("en")
            }
            LabeledContent(t("settings.projectsDir")) {
                HStack {
                    Text(store.value.general.projectsDirectory.path(percentEncoded: false))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button(t("project.changeLocation"), action: pickDirectory)
                    Button(t("settings.reset")) { store.value.general.projectsDir = "" }
                        .disabled(store.value.general.projectsDir.isEmpty)
                }
            }
            Toggle(t("settings.restore"), isOn: $store.value.general.restoreSession)
            Section {
                Toggle(t("curl.mask"), isOn: $store.value.copy.maskSecrets)
            } footer: {
                Text(t("curl.maskHint"))
            }
        }
        .formStyle(.grouped)
    }

    private func pickDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.settings.value.general.projectsDirectory
        if panel.runModal() == .OK, let url = panel.url { model.settings.value.general.projectsDir = url.path }
    }
}

struct RequestsSettingsTab: View {
    @Environment(AppModel.self) private var model

    private static func durationLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: t("settings.noLimit")
        case ..<60: "\(seconds) s"
        case 60...: seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) s"
        default: "\(seconds) s"
        }
    }

    var body: some View {
        @Bindable var store = model.settings
        let timeoutSeconds = Binding(
            get: { store.value.requests.timeoutMs / 1000 },
            set: { store.value.requests.timeoutMs = max(0, $0) * 1000 })
        Form {
            Section {
                Toggle(t("settings.followRedirects"), isOn: $store.value.requests.followRedirects)
                StepPicker(title: t("settings.maxRedirects"), value: $store.value.requests.maxRedirects,
                           steps: [1, 3, 5, 10, 50], label: String.init)
                    .disabled(!store.value.requests.followRedirects)
                StepPicker(title: t("settings.timeout"), value: timeoutSeconds, steps: [5, 10, 30, 60, 300],
                           label: Self.durationLabel)
                Toggle(t("settings.cookieJar"), isOn: $store.value.requests.cookieJar)
                EditRow(title: t("settings.userAgent"), value: store.value.requests.userAgent,
                        placeholder: store.userAgent) { store.value.requests.userAgent = $0 }
            } header: {
                Text(t("settings.section.requests"))
            } footer: {
                Text(t("settings.requestsHint"))
            }
            Section {
                Toggle(t("settings.verifyTLS"), isOn: $store.value.requests.verifyTLS)
            } header: {
                Text(t("settings.section.advanced"))
            } footer: {
                Text(t("settings.verifyTLS.hint"))
            }
        }
        .formStyle(.grouped)
    }
}

struct ResponsesSettingsTab: View {
    @Environment(AppModel.self) private var model

    /// 0 znamená vždy ručně (automatické formátování vypnuté).
    private static func sizeLabel(_ megabytes: Int) -> String {
        switch megabytes {
        case 0: t("settings.manual")
        case 1000...: megabytes % 1000 == 0 ? "\(megabytes / 1000) GB" : "\(megabytes) MB"
        default: "\(megabytes) MB"
        }
    }

    var body: some View {
        @Bindable var store = model.settings
        Form {
            Section {
                StepPicker(title: t("settings.maxBody"), detail: t("settings.maxBody.hint"),
                           value: $store.value.responses.maxBodyMB,
                           steps: [1, 2, 5, 10, 25, 50, 100], label: Self.sizeLabel)
                StepPicker(title: t("settings.historyLimit"), detail: t("settings.historyLimit.hint"),
                           value: $store.value.responses.historyLimit,
                           steps: [0, 10, 20, 50, 100],
                           label: { $0 == 0 ? t("settings.historyOff") : String($0) })
                StepPicker(title: t("settings.autoPretty"), detail: t("settings.autoPretty.hint"),
                           value: $store.value.responses.autoPrettyMB,
                           steps: [0, 1, 2, 5, 10, 25, 50, 100], label: Self.sizeLabel)
            }
        }
        .formStyle(.grouped)
    }
}
